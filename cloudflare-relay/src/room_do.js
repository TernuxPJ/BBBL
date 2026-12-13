import { DurableObject } from 'cloudflare:workers';

const MAX_USERS_PER_ROOM = 2;
const MAX_HISTORY_MESSAGES = 500;
const MAX_WS_FRAME_BYTES = 350 * 1024; // Keep every WS frame safely under Cloudflare's 1 MiB limit
const MAX_SINGLE_MSG_BYTES = 920 * 1024;
const INLINE_MEDIA_THRESHOLD_BYTES = 660 * 1024;
const MAX_MEDIA_UPLOAD_BYTES = 10 * 1024 * 1024; // 10 MB chunked media limit
const MAX_MEDIA_CHUNKS = 256;
const MEDIA_REF_PREFIX = '__bbbl_media__:';
const SQLITE_FREE_TIER_LIMIT_BYTES = 5 * 1024 * 1024 * 1024; // 5 GB Cloudflare Workers Free SQLite quota

function sanitizeFilename(raw) {
  const cleaned = String(raw || 'attachment.bin')
    .replace(/[\r\n"\\\/:*?<>|]+/g, '_')
    .trim();
  return cleaned.slice(0, 140) || 'attachment.bin';
}

function base64ToUint8Array(b64) {
  const binary = atob(b64);
  const len = binary.length;
  const bytes = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export class BbblRoom extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.ctx = ctx;
    this.env = env;
    this.sql = ctx.storage.sql;
    this._initSchema();
  }

  _initSchema() {
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS peers (
        user_id TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'online',
        location TEXT NOT NULL DEFAULT 'At Desk',
        custom_note TEXT NOT NULL DEFAULT '',
        avatar_data TEXT,
        return_at TEXT,
        last_seen TEXT NOT NULL,
        updated_via_voice INTEGER NOT NULL DEFAULT 0,
        joined_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS messages (
        id TEXT PRIMARY KEY,
        sender_id TEXT NOT NULL,
        sender_name TEXT NOT NULL,
        body TEXT NOT NULL DEFAULT '',
        image_data TEXT,
        timestamp TEXT NOT NULL,
        read_by TEXT NOT NULL DEFAULT '[]',
        edited_at TEXT,
        reply_to_id TEXT,
        reply_to_sender TEXT,
        reply_to_body TEXT,
        reactions TEXT NOT NULL DEFAULT '{}',
        pinned INTEGER NOT NULL DEFAULT 0
      );

      CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp);

      CREATE TABLE IF NOT EXISTS schedules (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        scheduled_for TEXT NOT NULL,
        created_by TEXT NOT NULL,
        created_by_name TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS media_meta (
        upload_id TEXT PRIMARY KEY,
        sender_id TEXT NOT NULL,
        mime TEXT NOT NULL,
        file_name TEXT NOT NULL,
        total_bytes INTEGER NOT NULL,
        total_chunks INTEGER NOT NULL,
        completed INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS media_chunks (
        upload_id TEXT NOT NULL,
        chunk_index INTEGER NOT NULL,
        data TEXT NOT NULL,
        PRIMARY KEY (upload_id, chunk_index)
      );
    `);

    // Safe forward-compatible migrations for existing SQLite Durable Object rooms
    const migrations = [
      'ALTER TABLE messages ADD COLUMN edited_at TEXT',
      'ALTER TABLE messages ADD COLUMN reply_to_id TEXT',
      'ALTER TABLE messages ADD COLUMN reply_to_sender TEXT',
      'ALTER TABLE messages ADD COLUMN reply_to_body TEXT',
      "ALTER TABLE messages ADD COLUMN reactions TEXT NOT NULL DEFAULT '{}'",
      'ALTER TABLE messages ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0',
    ];
    for (const stmt of migrations) {
      try {
        this.sql.exec(stmt);
      } catch (_) {}
    }
    // Scrub legacy false-positive Intel LMS.exe -> "Playing Last Man Standing" presence rows
    try {
      this.sql.exec(
        "UPDATE peers SET location = 'At Desk', custom_note = '', status = CASE WHEN status = 'gaming' THEN 'online' ELSE status END WHERE LOWER(custom_note) LIKE '%last man standing%' OR (status = 'offline' AND (LOWER(location) = 'in game' OR LOWER(custom_note) LIKE 'playing %'))"
      );
    } catch (_) {}
  }

  _serializeMessageRow(r) {
    let readBy = [];
    try {
      readBy = JSON.parse(r.read_by || '[]');
    } catch (_) {
      readBy = [];
    }
    let reactions = {};
    try {
      const parsed = JSON.parse(r.reactions || '{}');
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        reactions = parsed;
      }
    } catch (_) {
      reactions = {};
    }
    return {
      id: r.id,
      sender_id: r.sender_id,
      sender_name: r.sender_name,
      body: r.body,
      image_data: r.image_data || null,
      timestamp: r.timestamp,
      read_by: Array.isArray(readBy) ? readBy : [],
      edited_at: r.edited_at || null,
      reply_to_id: r.reply_to_id || null,
      reply_to_sender: r.reply_to_sender || null,
      reply_to_body: r.reply_to_body || null,
      reactions,
      pinned: Boolean(r.pinned),
    };
  }

  _cleanupMediaUpload(uploadId) {
    if (!uploadId) return;
    try {
      this.sql.exec('DELETE FROM media_chunks WHERE upload_id = ?', uploadId);
      this.sql.exec('DELETE FROM media_meta WHERE upload_id = ?', uploadId);
    } catch (_) {}
  }

  _getStorageStats(roomCode = null) {
    let usedBytes = Number(this.sql.databaseSize || 0);
    if (!Number.isFinite(usedBytes) || usedBytes <= 0) {
      try {
        const pc = Number(this.sql.exec('PRAGMA page_count').one()?.page_count || 0);
        const ps = Number(this.sql.exec('PRAGMA page_size').one()?.page_size || 4096);
        usedBytes = pc * ps;
      } catch (_) {
        usedBytes = 0;
      }
    }
    const limitBytes = SQLITE_FREE_TIER_LIMIT_BYTES;
    const remainingBytes = Math.max(0, limitBytes - usedBytes);
    const usedPercent = Number(((usedBytes / limitBytes) * 100).toFixed(4));

    const msgRow = this.sql.exec('SELECT COUNT(*) AS cnt FROM messages').one();
    const voiceRow = this.sql.exec("SELECT COUNT(*) AS cnt FROM messages WHERE image_data LIKE 'data:audio/%' OR body LIKE '__bbbl_voice__:%'").one();
    const photoRow = this.sql.exec("SELECT COUNT(*) AS cnt FROM messages WHERE image_data IS NOT NULL AND image_data != '' AND image_data NOT LIKE 'data:audio/%' AND body NOT LIKE '__bbbl_voice__:%' AND body NOT LIKE '__bbbl_file__:%'").one();
    const schedRow = this.sql.exec('SELECT COUNT(*) AS cnt FROM schedules').one();
    const peerRow = this.sql.exec('SELECT COUNT(*) AS cnt FROM peers').one();
    let resolvedRoom = roomCode || '';
    if (!resolvedRoom) {
      try {
        const bound = this.sql.exec("SELECT value FROM worker_meta WHERE key = 'bound_room'").toArray();
        if (bound.length > 0 && bound[0].value) resolvedRoom = String(bound[0].value);
      } catch (_) {}
    }

    return {
      used_bytes: usedBytes,
      limit_bytes: limitBytes,
      remaining_bytes: remainingBytes,
      used_percent: usedPercent,
      message_count: Number(msgRow?.cnt || 0),
      photo_count: Number(photoRow?.cnt || 0),
      voice_count: Number(voiceRow?.cnt || 0),
      schedule_count: Number(schedRow?.cnt || 0),
      peer_count: Number(peerRow?.cnt || 0),
      online_sockets: this.ctx.getWebSockets().length,
      max_users: MAX_USERS_PER_ROOM,
      room_code: resolvedRoom,
      db_engine: 'Cloudflare Durable Objects SQLite',
      updated_at: new Date().toISOString(),
    };
  }

  _getAllPeers() {
    const connectedIds = new Set();
    for (const ws of this.ctx.getWebSockets()) {
      const att = ws.deserializeAttachment();
      if (att && att.userId) connectedIds.add(att.userId);
    }
    const rows = this.sql.exec('SELECT * FROM peers ORDER BY joined_at ASC').toArray();
    return rows.map((r) => ({
      user_id: r.user_id,
      display_name: r.display_name,
      status: connectedIds.has(r.user_id) ? r.status : 'offline',
      location: r.location,
      custom_note: r.custom_note,
      avatar_data: r.avatar_data || null,
      return_at: r.return_at || null,
      last_seen: r.last_seen,
      updated_via_voice: Boolean(r.updated_via_voice),
    }));
  }

  _getRecentMessages() {
    const rows = this.sql
      .exec('SELECT * FROM messages ORDER BY timestamp DESC LIMIT ?', MAX_HISTORY_MESSAGES)
      .toArray()
      .reverse();
    return rows.map((r) => this._serializeMessageRow(r));
  }

  _getAllSchedules() {
    const rows = this.sql.exec('SELECT * FROM schedules ORDER BY scheduled_for ASC').toArray();
    return rows.map((r) => ({
      id: r.id,
      title: r.title,
      note: r.note,
      scheduled_for: r.scheduled_for,
      created_by: r.created_by,
      created_by_name: r.created_by_name,
      status: r.status,
      created_at: r.created_at,
    }));
  }

  _broadcast(packet, excludeWs = null) {
    const payload = JSON.stringify(packet);
    for (const ws of this.ctx.getWebSockets()) {
      if (ws === excludeWs) continue;
      try {
        ws.send(payload);
      } catch (_) {}
    }
  }

  _send(ws, packet) {
    try {
      ws.send(JSON.stringify(packet));
      return true;
    } catch (_) {
      return false;
    }
  }

  _sendRoomSnapshotChunked(ws, roomCode, peers, messages, schedules, stats) {
    const encoder = new TextEncoder();
    const SAFE_SNAPSHOT_BYTES = Math.min(240 * 1024, MAX_WS_FRAME_BYTES);
    const SAFE_BATCH_BYTES = Math.min(320 * 1024, MAX_WS_FRAME_BYTES);
    const MAX_SOLO_MSG_BYTES = 850 * 1024;

    const baseOverhead = encoder.encode(
      JSON.stringify({
        type: 'room_snapshot',
        room_code: roomCode,
        chunked_media: true,
        peers,
        messages: [],
        schedules,
        storage_stats: stats,
      })
    ).length;

    const initialBudget = Math.max(0, SAFE_SNAPSHOT_BYTES - baseOverhead);
    const initialMsgs = [];
    let initialBytes = 0;
    let splitIdx = messages.length;

    for (let i = messages.length - 1; i >= 0; i--) {
      const m = messages[i];
      const mBytes = encoder.encode(JSON.stringify(m)).length + 2;
      if (initialBytes + mBytes > initialBudget) {
        break;
      }
      initialMsgs.push(m);
      initialBytes += mBytes;
      splitIdx = i;
    }
    initialMsgs.reverse();

    const sentPrimary = this._send(ws, {
      type: 'room_snapshot',
      room_code: roomCode,
      chunked_media: true,
      peers,
      messages: initialMsgs,
      schedules,
      storage_stats: stats,
    });

    if (!sentPrimary) {
      const litePeers = peers.map((p) => ({ ...p, avatar_data: null }));
      this._send(ws, {
        type: 'room_snapshot',
        room_code: roomCode,
        chunked_media: true,
        peers: litePeers,
        messages: [],
        schedules,
        storage_stats: stats,
      });
      for (const p of peers) {
        this._send(ws, { type: 'presence_changed', presence: p });
      }
      splitIdx = messages.length;
    }

    if (splitIdx > 0) {
      let batch = [];
      let batchBytes = 0;
      for (let i = splitIdx - 1; i >= 0; i--) {
        const m = messages[i];
        const mBytes = encoder.encode(JSON.stringify(m)).length + 2;
        if (mBytes > MAX_SOLO_MSG_BYTES) {
          if (batch.length > 0) {
            batch.reverse();
            this._send(ws, { type: 'messages_batch', messages: batch });
            batch = [];
            batchBytes = 0;
          }
          if (!this._send(ws, { type: 'messages_batch', messages: [m] })) {
            this._send(ws, {
              type: 'messages_batch',
              messages: [{ ...m, image_data: null, audio_data: null }],
            });
          }
          continue;
        }
        if (batch.length > 0 && batchBytes + mBytes > SAFE_BATCH_BYTES) {
          batch.reverse();
          this._send(ws, { type: 'messages_batch', messages: batch });
          batch = [];
          batchBytes = 0;
        }
        batch.push(m);
        batchBytes += mBytes;
      }
      if (batch.length > 0) {
        batch.reverse();
        this._send(ws, { type: 'messages_batch', messages: batch });
      }
    }
  }

  async fetch(request) {
    const url = new URL(request.url);
    const roomCode = (url.searchParams.get('room') || 'BBBL-01').trim().toUpperCase();

    if (url.pathname === '/__lock_check') {
      this.sql.exec(`
        CREATE TABLE IF NOT EXISTS worker_meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        );
      `);
      const rows = this.sql.exec("SELECT value FROM worker_meta WHERE key = 'bound_room'").toArray();
      if (rows.length === 0) {
        this.sql.exec("INSERT INTO worker_meta (key, value) VALUES ('bound_room', ?)", roomCode);
        return new Response(
          JSON.stringify({ ok: true, bound_room: roomCode }),
          { headers: { 'Content-Type': 'application/json; charset=utf-8' } }
        );
      }
      const boundRoom = String(rows[0].value || '').trim().toUpperCase();
      if (boundRoom && boundRoom !== roomCode) {
        return new Response(
          JSON.stringify({ ok: false, bound_room: boundRoom }),
          { status: 403, headers: { 'Content-Type': 'application/json; charset=utf-8' } }
        );
      }
      return new Response(
        JSON.stringify({ ok: true, bound_room: boundRoom || roomCode }),
        { headers: { 'Content-Type': 'application/json; charset=utf-8' } }
      );
    }

    if (url.pathname === '/stats') {
      return new Response(
        JSON.stringify({
          ok: true,
          room_code: roomCode,
          storage_stats: this._getStorageStats(roomCode),
          online_sockets: this.ctx.getWebSockets().length,
        }),
        { headers: { 'Content-Type': 'application/json; charset=utf-8' } }
      );
    }

    if (url.pathname === '/media') {
      const uploadId = (url.searchParams.get('id') || '').trim();
      if (!uploadId) {
        return new Response('Missing media id', { status: 400 });
      }
      const metaRows = this.sql
        .exec('SELECT * FROM media_meta WHERE upload_id = ? AND completed = 1', uploadId)
        .toArray();
      if (metaRows.length === 0) {
        return new Response('Media not found', { status: 404 });
      }
      const meta = metaRows[0];
      const chunkRows = this.sql
        .exec('SELECT data FROM media_chunks WHERE upload_id = ? ORDER BY chunk_index ASC', uploadId)
        .toArray();
      if (chunkRows.length === 0) {
        return new Response('Media data unavailable', { status: 404 });
      }
      try {
        const b64 = chunkRows.map((r) => String(r.data || '')).join('');
        const bytes = base64ToUint8Array(b64);
        const safeName = sanitizeFilename(meta.file_name);
        return new Response(bytes, {
          status: 200,
          headers: {
            'Content-Type': String(meta.mime || 'application/octet-stream'),
            'Content-Length': String(bytes.byteLength),
            'Content-Disposition': `inline; filename="${safeName}"`,
            'Cache-Control': 'public, max-age=31536000, immutable',
          },
        });
      } catch (_) {
        return new Response('Failed to decode media payload', { status: 500 });
      }
    }

    if (url.pathname === '/ws') {
      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);

      this.ctx.acceptWebSocket(server);
      server.serializeAttachment({
        userId: null,
        displayName: 'Friend',
        roomCode,
      });

      return new Response(null, { status: 101, webSocket: client });
    }

    return new Response('Not Found', { status: 404 });
  }

  async webSocketMessage(ws, raw) {
    let packet;
    try {
      packet = JSON.parse(typeof raw === 'string' ? raw : new TextDecoder().decode(raw));
    } catch (_) {
      return;
    }
    if (!packet || typeof packet.type !== 'string') return;

    const meta = ws.deserializeAttachment() || { userId: null, displayName: 'Friend', roomCode: 'BBBL-01' };
    const nowIso = new Date().toISOString();

    switch (packet.type) {
      case 'heartbeat': {
        const ack = { type: 'heartbeat_ack', timestamp: nowIso };
        if (packet.include_peers === true) {
          ack.peers = this._getAllPeers();
        }
        this._send(ws, ack);
        break;
      }

      case 'join': {
        const roomCode = String(packet.room_code || meta.roomCode || 'BBBL-01').trim().toUpperCase();
        const userId = String(packet.user_id || '').trim();
        const displayName = String(packet.display_name || 'Friend').trim() || 'Friend';
        if (!userId) {
          this._send(ws, { type: 'error', message: 'Missing user_id in join packet.' });
          return;
        }

        const existingRows = this.sql.exec('SELECT * FROM peers WHERE user_id = ?', userId).toArray();
        let existing = existingRows.length > 0 ? existingRows[0] : null;

        if (!existing) {
          const countRow = this.sql.exec('SELECT COUNT(*) AS cnt FROM peers').one();
          const currentCount = Number(countRow?.cnt || 0);
          if (currentCount >= MAX_USERS_PER_ROOM) {
            const connectedIds = new Set();
            for (const s of this.ctx.getWebSockets()) {
              const att = s.deserializeAttachment();
              if (att && att.userId) connectedIds.add(att.userId);
            }
            const allPeers = this.sql.exec('SELECT * FROM peers ORDER BY last_seen ASC').toArray();
            const reclaimable = allPeers.find(
              (p) =>
                !connectedIds.has(p.user_id) &&
                String(p.display_name || '').trim().toLowerCase() === displayName.toLowerCase()
            );
            if (reclaimable) {
              this.sql.exec('UPDATE peers SET user_id = ? WHERE user_id = ?', userId, reclaimable.user_id);
              this.sql.exec('UPDATE messages SET sender_id = ? WHERE sender_id = ?', userId, reclaimable.user_id);
              existing = this.sql.exec('SELECT * FROM peers WHERE user_id = ?', userId).toArray()[0] || null;
            } else {
              this._send(ws, {
                type: 'room_full',
                max_users: MAX_USERS_PER_ROOM,
                room_code: roomCode,
                message: 'This room is full. Each room supports a maximum of 2 people.',
              });
              try {
                ws.close(4003, 'Room full (maximum 2 users)');
              } catch (_) {}
              return;
            }
          }
        }

        const nextMeta = { userId, displayName, roomCode };
        ws.serializeAttachment(nextMeta);

        if (existing) {
          const nextAvatar = packet.avatar_data !== undefined ? packet.avatar_data : existing.avatar_data;
          const nextStatus = existing.status === 'offline' ? 'online' : existing.status;
          this.sql.exec(
            `UPDATE peers SET display_name = ?, avatar_data = ?, status = ?, last_seen = ? WHERE user_id = ?`,
            displayName,
            nextAvatar || null,
            nextStatus,
            nowIso,
            userId
          );
        } else {
          this.sql.exec(
            `INSERT INTO peers (user_id, display_name, status, location, custom_note, avatar_data, return_at, last_seen, updated_via_voice, joined_at)
             VALUES (?, ?, 'online', 'At Desk', '', ?, NULL, ?, 0, ?)`,
            userId,
            displayName,
            packet.avatar_data || null,
            nowIso,
            nowIso
          );
        }

        const updatedPeer = this._getAllPeers().find((p) => p.user_id === userId);
        const stats = this._getStorageStats();

        this._sendRoomSnapshotChunked(
          ws,
          roomCode,
          this._getAllPeers(),
          this._getRecentMessages(),
          this._getAllSchedules(),
          stats
        );

        if (updatedPeer) {
          this._broadcast({ type: 'presence_changed', presence: updatedPeer, storage_stats: stats }, ws);
        }
        break;
      }

      case 'media_upload_start': {
        if (!meta.userId) return;
        const uploadId = String(packet.upload_id || '').trim();
        const totalChunks = Number(packet.total_chunks || 0);
        const totalBytes = Number(packet.total_bytes || 0);
        const mime = String(packet.mime || packet.mime_type || 'application/octet-stream').trim().slice(0, 120);
        const fileName = sanitizeFilename(packet.file_name || 'attachment.bin');

        if (!uploadId || totalChunks <= 0 || totalChunks > MAX_MEDIA_CHUNKS) {
          this._send(ws, { type: 'media_upload_error', upload_id: uploadId, message: 'Invalid chunk count.' });
          return;
        }
        if (totalBytes <= 0 || totalBytes > MAX_MEDIA_UPLOAD_BYTES) {
          this._send(ws, {
            type: 'media_upload_error',
            upload_id: uploadId,
            message: 'File exceeds the 10 MB attachment limit.',
          });
          return;
        }

        this._cleanupMediaUpload(uploadId);
        this.sql.exec(
          `INSERT INTO media_meta (upload_id, sender_id, mime, file_name, total_bytes, total_chunks, completed, created_at)
           VALUES (?, ?, ?, ?, ?, ?, 0, ?)`,
          uploadId,
          meta.userId,
          mime,
          fileName,
          totalBytes,
          totalChunks,
          nowIso
        );
        this._send(ws, { type: 'media_upload_ready', upload_id: uploadId });
        break;
      }

      case 'media_upload_chunk': {
        if (!meta.userId) return;
        const uploadId = String(packet.upload_id || '').trim();
        const rawIdx = packet.chunk_index !== undefined ? packet.chunk_index : packet.seq;
        const chunkIndex = Number(rawIdx);
        const data = typeof packet.data === 'string'
          ? packet.data
          : (typeof packet.data_b64 === 'string' ? packet.data_b64 : '');
        if (!uploadId || !Number.isInteger(chunkIndex) || chunkIndex < 0 || !data) {
          if (uploadId) {
            this._send(ws, { type: 'media_upload_error', upload_id: uploadId, message: 'Malformed media chunk payload.' });
          }
          return;
        }

        const metaRows = this.sql
          .exec('SELECT sender_id, total_chunks FROM media_meta WHERE upload_id = ? AND completed = 0', uploadId)
          .toArray();
        if (metaRows.length === 0 || metaRows[0].sender_id !== meta.userId) {
          this._send(ws, { type: 'media_upload_error', upload_id: uploadId, message: 'Upload session not found.' });
          return;
        }
        const totalChunks = Number(metaRows[0].total_chunks || 1);
        if (chunkIndex >= totalChunks) return;

        this.sql.exec(
          'INSERT OR REPLACE INTO media_chunks (upload_id, chunk_index, data) VALUES (?, ?, ?)',
          uploadId,
          chunkIndex,
          data
        );
        const cntRow = this.sql
          .exec('SELECT COUNT(*) AS cnt FROM media_chunks WHERE upload_id = ?', uploadId)
          .one();
        this._send(ws, {
          type: 'media_chunk_ack',
          upload_id: uploadId,
          chunk_index: chunkIndex,
          seq: chunkIndex,
          received_chunks: Number(cntRow?.cnt || 0),
          total_chunks: totalChunks,
        });
        break;
      }

      case 'media_upload_cancel': {
        if (!meta.userId) return;
        const uploadId = String(packet.upload_id || '').trim();
        if (!uploadId) return;
        const metaRows = this.sql.exec('SELECT sender_id FROM media_meta WHERE upload_id = ?', uploadId).toArray();
        if (metaRows.length > 0 && metaRows[0].sender_id === meta.userId) {
          this._cleanupMediaUpload(uploadId);
        }
        break;
      }

      case 'media_upload_finish': {
        if (!meta.userId) return;
        const uploadId = String(packet.upload_id || '').trim();
        const clientId = typeof packet.client_id === 'string' && packet.client_id ? packet.client_id : null;
        if (!uploadId) return;

        const metaRows = this.sql
          .exec('SELECT * FROM media_meta WHERE upload_id = ? AND sender_id = ? AND completed = 0', uploadId, meta.userId)
          .toArray();
        if (metaRows.length === 0) {
          this._send(ws, { type: 'media_upload_error', upload_id: uploadId, message: 'Upload session expired.' });
          return;
        }
        const mInfo = metaRows[0];
        const chunkRows = this.sql
          .exec('SELECT data FROM media_chunks WHERE upload_id = ? ORDER BY chunk_index ASC', uploadId)
          .toArray();
        if (chunkRows.length < Number(mInfo.total_chunks)) {
          this._send(ws, {
            type: 'media_upload_error',
            upload_id: uploadId,
            message: `Incomplete upload (${chunkRows.length}/${mInfo.total_chunks} chunks).`,
          });
          return;
        }

        const totalB64Len = chunkRows.reduce((acc, r) => acc + String(r.data || '').length, 0);
        let imageData;
        if (totalB64Len <= INLINE_MEDIA_THRESHOLD_BYTES) {
          const fullB64 = chunkRows.map((r) => String(r.data || '')).join('');
          imageData = `data:${mInfo.mime};base64,${fullB64}`;
          this._cleanupMediaUpload(uploadId);
        } else {
          this.sql.exec('UPDATE media_meta SET completed = 1 WHERE upload_id = ?', uploadId);
          imageData = `${MEDIA_REF_PREFIX}${uploadId}`;
        }

        const body = String(packet.body || '').trim();
        const replyToId = typeof packet.reply_to_id === 'string' && packet.reply_to_id ? packet.reply_to_id : null;
        const replyToSender = typeof packet.reply_to_sender === 'string' && packet.reply_to_sender ? packet.reply_to_sender : null;
        const replyToBody = typeof packet.reply_to_body === 'string' && packet.reply_to_body ? packet.reply_to_body.slice(0, 160) : null;

        const id = crypto.randomUUID();
        const readBy = [meta.userId];

        this.sql.exec(
          `INSERT INTO messages (id, sender_id, sender_name, body, image_data, timestamp, read_by, reply_to_id, reply_to_sender, reply_to_body, reactions, pinned)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '{}', 0)`,
          id,
          meta.userId,
          meta.displayName,
          body,
          imageData,
          nowIso,
          JSON.stringify(readBy),
          replyToId,
          replyToSender,
          replyToBody
        );

        const msg = {
          id,
          sender_id: meta.userId,
          sender_name: meta.displayName,
          body,
          image_data: imageData,
          timestamp: nowIso,
          read_by: readBy,
          edited_at: null,
          reply_to_id: replyToId,
          reply_to_sender: replyToSender,
          reply_to_body: replyToBody,
          reactions: {},
          pinned: false,
        };

        const stats = this._getStorageStats();
        this._broadcast({
          type: 'message_received',
          message: msg,
          client_id: clientId,
          storage_stats: stats,
        });
        break;
      }

      case 'send_message': {
        if (!meta.userId) return;
        const body = String(packet.body || '').trim();
        const imageData = typeof packet.image_data === 'string' && packet.image_data.length > 0 ? packet.image_data : null;
        const clientId = typeof packet.client_id === 'string' && packet.client_id ? packet.client_id : null;
        if (!body && !imageData) return;
        if (imageData && imageData.length > MAX_SINGLE_MSG_BYTES) {
          this._send(ws, {
            type: 'error',
            message: 'Media attachment is too large for a single frame. Please update BBBL or use chunked upload.',
          });
          return;
        }

        const replyToId = typeof packet.reply_to_id === 'string' && packet.reply_to_id ? packet.reply_to_id : null;
        const replyToSender = typeof packet.reply_to_sender === 'string' && packet.reply_to_sender ? packet.reply_to_sender : null;
        const replyToBody = typeof packet.reply_to_body === 'string' && packet.reply_to_body ? packet.reply_to_body.slice(0, 160) : null;

        const id = crypto.randomUUID();
        const readBy = [meta.userId];

        this.sql.exec(
          `INSERT INTO messages (id, sender_id, sender_name, body, image_data, timestamp, read_by, reply_to_id, reply_to_sender, reply_to_body, reactions, pinned)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '{}', 0)`,
          id,
          meta.userId,
          meta.displayName,
          body,
          imageData,
          nowIso,
          JSON.stringify(readBy),
          replyToId,
          replyToSender,
          replyToBody
        );

        const msg = {
          id,
          sender_id: meta.userId,
          sender_name: meta.displayName,
          body,
          image_data: imageData,
          timestamp: nowIso,
          read_by: readBy,
          edited_at: null,
          reply_to_id: replyToId,
          reply_to_sender: replyToSender,
          reply_to_body: replyToBody,
          reactions: {},
          pinned: false,
        };

        const stats = this._getStorageStats();
        this._broadcast({
          type: 'message_received',
          message: msg,
          client_id: clientId,
          storage_stats: stats,
        });
        break;
      }

      case 'edit_message': {
        if (!meta.userId || !packet.message_id) return;
        const msgId = String(packet.message_id);
        const newBody = String(packet.body || '').trim();
        if (!newBody) return;
        const rows = this.sql.exec('SELECT * FROM messages WHERE id = ?', msgId).toArray();
        if (rows.length === 0 || rows[0].sender_id !== meta.userId) return;

        this.sql.exec('UPDATE messages SET body = ?, edited_at = ? WHERE id = ?', newBody, nowIso, msgId);
        const updated = this.sql.exec('SELECT * FROM messages WHERE id = ?', msgId).toArray()[0];
        if (updated) {
          this._broadcast({
            type: 'message_updated',
            message: this._serializeMessageRow(updated),
            storage_stats: this._getStorageStats(),
          });
        }
        break;
      }

      case 'delete_message': {
        if (!meta.userId || !packet.message_id) return;
        const msgId = String(packet.message_id);
        const rows = this.sql.exec('SELECT sender_id, sender_name, image_data FROM messages WHERE id = ?', msgId).toArray();
        if (rows.length === 0) {
          this._send(ws, {
            type: 'message_deleted',
            message_id: msgId,
            storage_stats: this._getStorageStats(),
          });
          break;
        }
        const isOwner =
          rows[0].sender_id === meta.userId ||
          (meta.displayName && rows[0].sender_name === meta.displayName);
        if (!isOwner) return;

        const imgData = String(rows[0].image_data || '');
        if (imgData.startsWith(MEDIA_REF_PREFIX)) {
          this._cleanupMediaUpload(imgData.slice(MEDIA_REF_PREFIX.length));
        }

        this.sql.exec('DELETE FROM messages WHERE id = ?', msgId);
        this._broadcast({
          type: 'message_deleted',
          message_id: msgId,
          storage_stats: this._getStorageStats(),
        });
        break;
      }

      case 'react_message': {
        if (!meta.userId || !packet.message_id || !packet.emoji) return;
        const msgId = String(packet.message_id);
        const emoji = String(packet.emoji).trim().slice(0, 8);
        if (!emoji) return;
        const rows = this.sql.exec('SELECT * FROM messages WHERE id = ?', msgId).toArray();
        if (rows.length === 0) return;

        let reactions = {};
        try {
          const parsed = JSON.parse(rows[0].reactions || '{}');
          if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) reactions = parsed;
        } catch (_) {
          reactions = {};
        }

        const list = Array.isArray(reactions[emoji]) ? reactions[emoji].map(String) : [];
        const idx = list.indexOf(meta.userId);
        if (idx >= 0) {
          list.splice(idx, 1);
        } else {
          list.push(meta.userId);
        }
        if (list.length === 0) {
          delete reactions[emoji];
        } else {
          reactions[emoji] = list;
        }

        this.sql.exec('UPDATE messages SET reactions = ? WHERE id = ?', JSON.stringify(reactions), msgId);
        const updated = this.sql.exec('SELECT * FROM messages WHERE id = ?', msgId).toArray()[0];
        if (updated) {
          this._broadcast({
            type: 'message_updated',
            message: this._serializeMessageRow(updated),
          });
        }
        break;
      }

      case 'pin_message': {
        if (!meta.userId || !packet.message_id) return;
        const msgId = String(packet.message_id);
        const pinned = packet.pinned ? 1 : 0;
        const rows = this.sql.exec('SELECT * FROM messages WHERE id = ?', msgId).toArray();
        if (rows.length === 0) return;

        this.sql.exec('UPDATE messages SET pinned = ? WHERE id = ?', pinned, msgId);
        const updated = this.sql.exec('SELECT * FROM messages WHERE id = ?', msgId).toArray()[0];
        if (updated) {
          this._broadcast({
            type: 'message_updated',
            message: this._serializeMessageRow(updated),
          });
        }
        break;
      }

      case 'mark_read': {
        if (!meta.userId || !Array.isArray(packet.message_ids) || packet.message_ids.length === 0) return;
        const updatedIds = [];
        for (const msgId of packet.message_ids) {
          const rows = this.sql.exec('SELECT read_by FROM messages WHERE id = ?', String(msgId)).toArray();
          if (rows.length === 0) continue;
          let list = [];
          try {
            list = JSON.parse(rows[0].read_by || '[]');
          } catch (_) {
            list = [];
          }
          if (!list.includes(meta.userId)) {
            list.push(meta.userId);
            this.sql.exec('UPDATE messages SET read_by = ? WHERE id = ?', JSON.stringify(list), String(msgId));
            updatedIds.push(String(msgId));
          }
        }
        if (updatedIds.length > 0) {
          this._broadcast({
            type: 'messages_read',
            reader_id: meta.userId,
            message_ids: updatedIds,
          });
        }
        break;
      }

      case 'typing': {
        if (!meta.userId) return;
        this._broadcast(
          {
            type: 'peer_typing',
            user_id: meta.userId,
            display_name: meta.displayName,
            is_typing: Boolean(packet.is_typing),
          },
          ws
        );
        break;
      }

      case 'update_presence': {
        if (!meta.userId) return;
        const existingRows = this.sql.exec('SELECT * FROM peers WHERE user_id = ?', meta.userId).toArray();
        if (existingRows.length === 0) return;
        const cur = existingRows[0];

        let status = String(packet.status || cur.status || 'online');
        let location = String(packet.location ?? cur.location ?? 'At Desk');
        let customNote = String(packet.custom_note ?? cur.custom_note ?? '');
        if (customNote.toLowerCase().includes('last man standing')) {
          customNote = '';
          if (location.toLowerCase() === 'in game') location = 'At Desk';
          if (status === 'gaming') status = 'online';
        }
        const avatarData = packet.avatar_data !== undefined ? packet.avatar_data : cur.avatar_data;
        const returnAt = packet.return_at !== undefined ? packet.return_at : cur.return_at;
        const viaVoice = packet.updated_via_voice ? 1 : 0;

        this.sql.exec(
          `UPDATE peers
             SET status = ?, location = ?, custom_note = ?, avatar_data = ?, return_at = ?, last_seen = ?, updated_via_voice = ?
           WHERE user_id = ?`,
          status,
          location,
          customNote,
          avatarData || null,
          returnAt || null,
          nowIso,
          viaVoice,
          meta.userId
        );

        const presence = this._getAllPeers().find((p) => p.user_id === meta.userId);
        const stats = this._getStorageStats();
        if (presence) {
          this._broadcast({ type: 'presence_changed', presence, storage_stats: stats });
        }
        break;
      }

      case 'create_schedule': {
        if (!meta.userId) return;
        const title = String(packet.title || '').trim();
        if (!title) return;
        const note = String(packet.note || '').trim();
        const scheduledFor = String(packet.scheduled_for || nowIso);
        const id = crypto.randomUUID();

        this.sql.exec(
          `INSERT INTO schedules (id, title, note, scheduled_for, created_by, created_by_name, status, created_at)
           VALUES (?, ?, ?, ?, ?, ?, 'accepted', ?)`,
          id,
          title,
          note,
          scheduledFor,
          meta.userId,
          meta.displayName,
          nowIso
        );

        const schedule = {
          id,
          title,
          note,
          scheduled_for: scheduledFor,
          created_by: meta.userId,
          created_by_name: meta.displayName,
          status: 'accepted',
          created_at: nowIso,
        };
        const stats = this._getStorageStats();
        this._broadcast({ type: 'schedule_upserted', schedule, storage_stats: stats });
        break;
      }

      case 'respond_schedule': {
        if (!meta.userId || !packet.schedule_id) return;
        const rows = this.sql.exec('SELECT * FROM schedules WHERE id = ?', String(packet.schedule_id)).toArray();
        if (rows.length === 0) return;
        const row = rows[0];
        const status = String(packet.status || row.status);
        let scheduledFor = row.scheduled_for;

        if (status === 'snoozed' && Number(packet.snooze_minutes) > 0) {
          const base = Math.max(Date.now(), Date.parse(row.scheduled_for) || Date.now());
          scheduledFor = new Date(base + Number(packet.snooze_minutes) * 60 * 1000).toISOString();
        }

        this.sql.exec(
          'UPDATE schedules SET status = ?, scheduled_for = ? WHERE id = ?',
          status,
          scheduledFor,
          row.id
        );

        const schedule = {
          id: row.id,
          title: row.title,
          note: row.note,
          scheduled_for: scheduledFor,
          created_by: row.created_by,
          created_by_name: row.created_by_name,
          status,
          created_at: row.created_at,
        };
        const stats = this._getStorageStats();
        this._broadcast({ type: 'schedule_upserted', schedule, storage_stats: stats });
        break;
      }

      case 'cancel_schedule': {
        if (!meta.userId || !packet.schedule_id) return;
        const id = String(packet.schedule_id);
        const rows = this.sql.exec('SELECT created_by FROM schedules WHERE id = ?', id).toArray();
        if (rows.length === 0) return;
        if (String(rows[0].created_by || '') !== String(meta.userId)) {
          this._send(ws, {
            type: 'error',
            message: 'Only the creator can delete this task.',
          });
          return;
        }
        this.sql.exec('DELETE FROM schedules WHERE id = ?', id);
        const stats = this._getStorageStats();
        this._broadcast({ type: 'schedule_removed', schedule_id: id, storage_stats: stats });
        break;
      }

      case 'nudge': {
        if (!meta.userId) return;
        this._broadcast(
          {
            type: 'nudge_received',
            from_user_id: meta.userId,
            from_name: meta.displayName,
            reason: String(packet.reason || 'Hey! Are you around?').trim(),
            timestamp: nowIso,
          },
          ws
        );
        break;
      }

      case 'clear_history': {
        if (!meta.userId) return;
        this.sql.exec('DELETE FROM messages');
        this.sql.exec('DELETE FROM media_chunks');
        this.sql.exec('DELETE FROM media_meta');
        try {
          this.sql.exec('VACUUM');
        } catch (_) {}
        const stats = this._getStorageStats();
        this._broadcast({ type: 'history_cleared', storage_stats: stats });
        break;
      }

      default:
        break;
    }
  }

  async webSocketClose(ws) {
    this._handleDisconnect(ws);
  }

  async webSocketError(ws) {
    this._handleDisconnect(ws);
  }

  _handleDisconnect(ws) {
    const meta = ws.deserializeAttachment();
    if (!meta || !meta.userId) return;

    const remainingForUser = this.ctx
      .getWebSockets()
      .filter((s) => s !== ws && s.deserializeAttachment()?.userId === meta.userId);
    if (remainingForUser.length > 0) return;

    const nowIso = new Date().toISOString();
    this.sql.exec(
      "UPDATE peers SET status = 'offline', last_seen = ?, location = CASE WHEN LOWER(location) = 'in game' THEN 'At Desk' ELSE location END, custom_note = CASE WHEN LOWER(custom_note) LIKE 'playing %' OR LOWER(custom_note) LIKE '%last man standing%' THEN '' ELSE custom_note END WHERE user_id = ?",
      nowIso,
      meta.userId
    );
    const peer = this._getAllPeers().find((p) => p.user_id === meta.userId);
    if (peer) {
      this._broadcast({ type: 'presence_changed', presence: peer, storage_stats: this._getStorageStats() }, ws);
    }
  }
}
