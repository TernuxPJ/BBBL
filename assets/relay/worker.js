import { BbblRoom } from './room_do.js';

export { BbblRoom };

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
};

function jsonResponse(payload, status = 200) {
  return new Response(JSON.stringify(payload, null, 2), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      ...CORS_HEADERS,
    },
  });
}

function normalizeRoomCode(raw) {
  const cleaned = String(raw || 'BBBL-01').trim().toUpperCase().replace(/[^A-Z0-9_-]/g, '');
  return cleaned.slice(0, 48) || 'BBBL-01';
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, '') || '/';

    if (path === '/' || path === '/health') {
      return jsonResponse({
        ok: true,
        service: 'bbbl-relay',
        version: '1.1.0',
        chunked_snapshot: true,
        max_users_per_room: 2,
        storage_engine: 'durable-object-sqlite',
        hibernation: true,
        timestamp: new Date().toISOString(),
      });
    }

    if (!env.BBBL_ROOM) {
      return jsonResponse({ ok: false, error: 'BBBL_ROOM Durable Object binding is missing.' }, 500);
    }

    const roomCode = normalizeRoomCode(url.searchParams.get('room'));
    const id = env.BBBL_ROOM.idFromName(roomCode);
    const stub = env.BBBL_ROOM.get(id);

    if (path === '/stats') {
      const forwardUrl = new URL(request.url);
      forwardUrl.pathname = '/stats';
      forwardUrl.searchParams.set('room', roomCode);
      const res = await stub.fetch(forwardUrl.toString(), { method: 'GET' });
      const data = await res.json();
      return jsonResponse(data, res.status);
    }

    if (path === '/ws') {
      if ((request.headers.get('Upgrade') || '').toLowerCase() !== 'websocket') {
        return jsonResponse({ ok: false, error: 'Expected WebSocket Upgrade header on /ws.' }, 426);
      }
      const forwardUrl = new URL(request.url);
      forwardUrl.pathname = '/ws';
      forwardUrl.searchParams.set('room', roomCode);
      return stub.fetch(new Request(forwardUrl.toString(), request));
    }

    return jsonResponse({ ok: false, error: 'Not Found', endpoints: ['/health', '/ws?room=CODE', '/stats?room=CODE'] }, 404);
  },
};
