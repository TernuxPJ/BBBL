(() => {
  'use strict';

  // Clear any stale browser/SW caches on bbbl.ir
  if ('caches' in window) {
    caches.keys().then((keys) => keys.forEach((k) => caches.delete(k))).catch(() => {});
  }
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.getRegistrations().then((regs) => regs.forEach((r) => r.unregister())).catch(() => {});
  }

  const FALLBACK_VERSION = 'v1.0.8';
  const RELEASE_MANIFEST = './release.json';
  const RELEASES_URL = '#download';

  const i18n = {
    en: {
      nav_features: 'Features',
      nav_setup: 'Quick Setup',
      nav_faq: 'FAQ',
      nav_releases: 'Releases',
      nav_download: 'Download',
      hero_badge: 'Windows 10 / 11 (x64) · Strict 2-Person Private Rooms',
      hero_title: 'A private space built strictly for two.',
      hero_sub: 'Fast monochrome desktop chat with voice messages, Apple emojis, live game presence, Telegram-style proxy support, and a 1-click private relay you own completely.',
      hero_dl: 'Download for Windows',
      hero_releases: 'All Releases',
      hero_free: '100% Free · Official Windows x64 Build',
      hero_changelog: 'Release Notes',
      tab_chat: 'Chat',
      tab_proxy: 'Proxy',
      demo_you: 'You',
      demo_partner: 'Partner',
      demo_partner_sub: 'In Game · Live',
      demo_route: 'Route',
      demo_placeholder: 'Type a message in English or فارسی (click any bubble to react)...',
      demo_send: 'Send',
      st_online: 'Online',
      st_gaming: 'Gaming',
      st_afk: 'AFK',
      st_busy: 'Busy',
      proxy_panel_title: 'Telegram-Style Proxy Manager',
      proxy_panel_sub: 'Switch routes instantly with live latency checks and auto-failover.',
      feat_eyebrow: 'Built for Speed & Privacy',
      feat_title: "Everything a 2-person messenger needs. Nothing it doesn't.",
      feat_desc: 'Zero bloat, zero ads, zero third-party tracking. Pure monochrome desktop focus.',
      f1_t: 'Strict 2-Person Rooms',
      f1_d: 'Enforced directly on your private relay server. Any third connection is automatically rejected so your room stays strictly between two people.',
      f2_t: 'Voice Messages',
      f2_d: 'Record and send crisp voice notes straight from the chat bar with inline playback, duration tracking, and instant microphone selection.',
      f3_t: 'SOCKS5, HTTP & MTProto Proxy',
      f3_d: 'Telegram-inspired proxy settings with custom server lists, live ping checks, system proxy mode, and auto-switch when direct connections are blocked.',
      f4_t: 'Apple Emojis & Full Controls',
      f4_d: 'Complete offline Apple emoji set in messages & reactions, plus reply, edit, 1-way & 2-way delete, pin, photo lightbox, search, and chat export.',
      f5_t: 'Live Game Detection',
      f5_d: 'Automatically detects 70+ PC games in the background with zero console flashes, shows what you are playing, and restores your status when you exit.',
      f6_t: '1-Click Private Relay',
      f6_d: 'Deploy or redeploy your own free Cloudflare relay straight from Settings in one click — no terminal, no server bills, 5 GB free room storage.',
      setup_eyebrow: 'Zero-Friction Onboarding',
      setup_title: 'Live in under 60 seconds',
      setup_desc: 'No accounts, no phone numbers, and no command-line setup required.',
      s1_t: 'Install BBBL',
      s1_d: 'Download the Windows x64 installer and launch BBBL. Offline English & Persian fonts are built right in.',
      s2_t: 'Deploy Your Relay',
      s2_d: 'Open Settings → Cloudflare Relay, paste an "Edit Cloudflare Workers" API token, and click Deploy Relay Now. Update anytime with 1 click.',
      s3_t: 'Share Your Room Code',
      s3_d: 'Send your relay URL and room code (like BBBL-01) to your partner. Once both of you join, the room locks strictly to you two.',
      faq_eyebrow: 'Questions',
      faq_title: 'Frequently Asked Questions',
      cta_title: 'Ready for your own private desktop space?',
      cta_desc: 'Download BBBL for Windows 10/11 and start chatting in a fast, monochrome room built exclusively for two.',
      footer_releases: 'Releases',
      toast_lang: 'Switched to English',
      toast_route: 'Active route:',
      toast_status: 'Status updated:',
      status_labels: {
        online: 'Online · At Desk',
        gaming: 'Playing · Valorant',
        idle: 'AFK · Back in 10m',
        busy: 'Busy · Do Not Disturb',
      },
      faqs: [
        {
          q: 'Is BBBL really free and self-hosted?',
          a: 'Yes. BBBL is 100% free to download and runs on your own Cloudflare Free Tier account, which includes 5 GB of private room storage and automatic WebSocket Hibernation at $0/month.',
        },
        {
          q: 'What if direct WebSocket connections are restricted on my network?',
          a: 'Open Proxy Settings inside BBBL to add SOCKS5, HTTP, or MTProto proxies, run live latency checks, or enable auto-switch failover so your chat stays connected.',
        },
        {
          q: 'Does BBBL support Persian (Farsi) and Apple Emojis?',
          a: 'Yes. Inter, Vazirmatn, JetBrainsMono fonts and the full Apple emoji set are bundled offline inside BBBL with automatic per-message RTL/LTR direction detection.',
        },
        {
          q: 'Can I delete messages for both sides or minimize to the system tray?',
          a: 'Yes. Every message supports reply, edit, 1-way delete (Delete for Me), and 2-way delete (Delete for Everyone). Closing the window lets you minimize cleanly to the Windows system tray or quit instantly.',
        },
      ],
    },
    fa: {
      nav_features: 'امکانات',
      nav_setup: 'راه‌اندازی سریع',
      nav_faq: 'سوالات متداول',
      nav_releases: 'نسخه‌ها',
      nav_download: 'دانلود',
      hero_badge: 'ویندوز ۱۰ و ۱۱ (۶۴ بیتی) · اتاق اختصاصی دقیقاً برای دو نفر',
      hero_title: 'یک فضای کاملاً خصوصی، فقط برای دو نفر.',
      hero_sub: 'پیام‌رسان دسکتاپ سریع و مونوکروم با ویس‌مسیج، اموجی‌های اپل، نمایش زنده بازی‌ها، پروکسی تلگرامی (SOCKS5 / HTTP / MTProto) و راه‌اندازی سرور شخصی با یک کلیک.',
      hero_dl: 'دانلود نسخه ویندوز',
      hero_releases: 'همه نسخه‌ها',
      hero_free: '۱۰۰٪ رایگان · دانلود مستقیم از ریلیز گیت‌هاب',
      hero_changelog: 'تغییرات نسخه',
      tab_chat: 'چت زنده',
      tab_proxy: 'پروکسی',
      demo_you: 'شما',
      demo_partner: 'مخاطب',
      demo_partner_sub: 'در حال بازی · آنلاین',
      demo_route: 'مسیر اتصال',
      demo_placeholder: 'پیامی به فارسی یا انگلیسی بنویسید (روی هر پیام کلیک کنید تا ری‌اکشن بزنید)...',
      demo_send: 'ارسال',
      st_online: 'آنلاین',
      st_gaming: 'در حال بازی',
      st_afk: 'غایب',
      st_busy: 'مشغول',
      proxy_panel_title: 'مدیریت پروکسی شبیه تلگرام',
      proxy_panel_sub: 'تغییر سریع مسیر اتصال همراه با تست پینگ زنده و سوییچ خودکار.',
      feat_eyebrow: 'ساخته‌شده برای سرعت و حریم خصوصی',
      feat_title: 'هرچی یک پیام‌رسان دو نفره نیاز دارد، بدون شلوغی اضافه.',
      feat_desc: 'بدون تبلیغ، بدون ردیابی و بدون کندی؛ طراحی مونوکروم مشکی و سفید برای تمرکز کامل روی دسکتاپ.',
      f1_t: 'قفل دقیق دو نفره روی سرور',
      f1_d: 'محدودیت دو نفر مستقیماً روی سرور شخصی شما اعمال می‌شود و هر اتصال سومی به‌صورت خودکار رد می‌شود.',
      f2_t: 'ارسال و پخش ویس‌مسیج',
      f2_d: 'ضبط و ارسال سریع پیام صوتی مستقیم از نوار چت با پخش داخلی، نمایش زمان و انتخاب میکروفون ویندوز.',
      f3_t: 'پروکسی SOCKS5، HTTP و MTProto',
      f3_d: 'تنظیمات پروکسی به سبک تلگرام با لیست پروکسی دلخواه، تست پینگ زنده، پروکسی سیستم و سوییچ خودکار در صورت محدودیت شبکه.',
      f4_t: 'اموجی‌های اپل و امکانات کامل',
      f4_d: 'پکیج کامل اموجی‌های اپل در متن و ری‌اکشن‌ها به همراه ریپلای، ویرایش، حذف یک‌طرفه و دوطرفه، پین، زوم عکس، جستجو و دانلود پیام‌ها.',
      f5_t: 'تشخیص خودکار بازی‌ها',
      f5_d: 'تشخیص بیش از ۷۰ بازی کامپیوتری در پس‌زمینه بدون باز شدن پنجره اضافه و بازگشت خودکار وضعیت پس از خروج از بازی.',
      f6_t: 'راه‌اندازی و آپدیت با ۱ کلیک',
      f6_d: 'سرور شخصی خود را با یک کلیک از داخل تنظیمات روی Cloudflare رایگان بسازید یا هر زمان خواستید Redeploy کنید (۵ گیگابایت فضای رایگان).',
      setup_eyebrow: 'راه‌اندازی بدون دردسر',
      setup_title: 'کمتر از ۶۰ ثانیه آماده استفاده',
      setup_desc: 'بدون نیاز به شماره موبایل، ثبت‌نام یا اجرای دستورهای پیچیده.',
      s1_t: 'نصب BBBL',
      s1_d: 'نصاب ۶۴ بیتی ویندوز را از ریلیز گیت‌هاب دانلود و اجرا کنید. فونت‌های فارسی و انگلیسی به‌صورت آفلاین داخل برنامه هستند.',
      s2_t: 'دیپلوی سرور شخصی',
      s2_d: 'در بخش Settings ← Cloudflare Relay توکن API را وارد کنید و روی Deploy Relay Now بزنید.',
      s3_t: 'اشتراک‌گذاری کد اتاق',
      s3_d: 'آدرس سرور و کد اتاق (مثلاً BBBL-01) را برای مخاطب بفرستید؛ پس از ورود هر دو نفر، اتاق فقط برای شما دو نفر قفل می‌شود.',
      faq_eyebrow: 'سوالات پرتکرار',
      faq_title: 'پاسخ به سوالات رایج',
      cta_title: 'آماده ساخت فضای خصوصی خودت هستی؟',
      cta_desc: 'نسخه ویندوز BBBL را دانلود کن و در یک محیط سریع و مونوکروم فقط برای دو نفر چت کن.',
      footer_releases: 'ریلیزها',
      toast_lang: 'زبان به فارسی تغییر کرد',
      toast_route: 'مسیر فعال:',
      toast_status: 'وضعیت جدید:',
      status_labels: {
        online: 'آنلاین · پشت سیستم',
        gaming: 'در حال بازی · Valorant',
        idle: 'غایب · ۱۰ دقیقه دیگر برمی‌گردم',
        busy: 'مشغول · مزاحم نشوید',
      },
      faqs: [
        {
          q: 'آیا BBBL کاملاً رایگان است؟',
          a: 'بله، دانلود و استفاده از BBBL کاملاً رایگان است و روی پلن رایگان Cloudflare با ۵ گیگابایت فضای ذخیره‌سازی خصوصی بدون هیچ هزینه‌ای اجرا می‌شود.',
        },
        {
          q: 'اگر اتصال مستقیم روی اینترنت محدود یا فیلتر باشد چه کار کنم؟',
          a: 'در بخش Proxy Settings می‌توانید پروکسی‌های SOCKS5، HTTP یا MTProto اضافه کنید، پینگ زنده بگیرید و سوییچ خودکار را فعال کنید.',
        },
        {
          q: 'آیا فارسی و اموجی‌های اپل را کامل پشتیبانی می‌کند؟',
          a: 'بله، فونت‌های Vazirmatn، Inter، JetBrainsMono و پکیج کامل اموجی‌های اپل به‌صورت آفلاین داخل برنامه قرار دارند و جهت هر پیام به‌صورت خودکار تشخیص داده می‌شود.',
        },
        {
          q: 'امکان حذف دوطرفه پیام و ماندن در System Tray وجود دارد؟',
          a: 'بله، هر پیام قابلیت ریپلای، ویرایش، حذف یک‌طرفه و حذف دوطرفه دارد. هنگام بستن برنامه هم می‌توانید آن را در Tray قرار دهید یا کاملاً ببندید.',
        },
      ],
    },
  };

  const state = {
    lang: localStorage.getItem('bbbl_lang') || 'en',
    tab: 'chat',
    status: 'online',
    activeProxyId: 'socks5',
    playingVoiceId: null,
    partnerTyping: false,
    release: {
      tag: FALLBACK_VERSION,
      url: RELEASES_URL,
      assetName: 'Setup-x64.exe',
      body: '• Pure Monochrome Black & White desktop UI\n• Full Apple Emojis in chat, reactions & picker\n• Voice messages (record & inline playback)\n• Telegram-style SOCKS5 / HTTP / MTProto proxy support\n• Smooth bottom-anchored chat scrolling\n• 1-Click Cloudflare Relay Deploy & Redeploy',
    },
    messages: [
      { id: 'm1', sender: 'peer', type: 'text', text: 'سلام! اومدی بازی کنیم؟ 🎮', time: '22:14', reactions: ['🔥'] },
      { id: 'm2', sender: 'peer', type: 'voice', duration: '0:09', time: '22:14', reactions: [] },
      { id: 'm3', sender: 'me', type: 'text', text: 'Yes! Give me 2 mins, switching to SOCKS5 route now.', time: '22:15', reactions: ['❤️'] },
    ],
    proxies: [
      { id: 'socks5', type: 'SOCKS5', addr: '127.0.0.1:10808', ping: '48ms' },
      { id: 'http', type: 'HTTP', addr: '127.0.0.1:10809', ping: '62ms' },
      { id: 'direct', type: 'DIRECT', addr: 'Direct WSS Tunnel', ping: '84ms' },
      { id: 'mtproto', type: 'MTPROTO', addr: 'proxy.bbbl.ir:443', ping: '71ms' },
    ],
  };

  const rtlRegex = /[\u0600-\u06FF]/;
  const $ = (id) => document.getElementById(id);
  let toastTimer = null;

  function showToast(msg) {
    const el = $('toast-pill');
    const txt = $('toast-text');
    if (!el || !txt) return;
    txt.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), 2200);
  }

  function applyTranslations() {
    const dict = i18n[state.lang];
    document.documentElement.lang = state.lang;
    document.documentElement.dir = state.lang === 'fa' ? 'rtl' : 'ltr';

    const seg = $('lang-segmented');
    if (seg) {
      seg.dataset.lang = state.lang;
      seg.querySelectorAll('.lang-opt').forEach((btn) => {
        btn.classList.toggle('active', btn.dataset.setLang === state.lang);
      });
    }

    document.querySelectorAll('[data-i18n]').forEach((el) => {
      const key = el.getAttribute('data-i18n');
      if (dict[key]) el.textContent = dict[key];
    });
    document.querySelectorAll('[data-i18n-placeholder]').forEach((el) => {
      const key = el.getAttribute('data-i18n-placeholder');
      if (dict[key]) el.setAttribute('placeholder', dict[key]);
    });

    $('self-status-text').textContent = dict.status_labels[state.status];
    renderFaq();
  }

  function switchLanguage(nextLang) {
    if (!nextLang || nextLang === state.lang) return;
    const loader = $('lang-loader');
    if (loader) loader.classList.add('active');

    const applyNext = () => {
      state.lang = nextLang;
      try { localStorage.setItem('bbbl_lang', nextLang); } catch (_) {}
      applyTranslations();
      renderChat();
      renderProxies();
      applyReleaseInfo();
    };

    const done = () => {
      if (loader) setTimeout(() => loader.classList.remove('active'), 180);
      showToast(i18n[state.lang].toast_lang);
    };

    if (document.startViewTransition) {
      try {
        const vt = document.startViewTransition(applyNext);
        vt.finished.finally(done);
        return;
      } catch (_) {}
    }

    // Fallback smooth OUT -> swap -> IN
    document.body.classList.add('lang-switching');
    setTimeout(() => {
      applyNext();
      requestAnimationFrame(() => {
        document.body.classList.remove('lang-switching');
        done();
      });
    }, 170);
  }

  function renderChat() {
    const feed = $('chat-feed');
    feed.innerHTML = '';
    const heights = [8, 14, 20, 12, 18, 22, 10, 16, 20, 13, 17, 9, 15, 19, 11, 14];
    const quickCycle = ['❤️', '👍', '🔥', '😂'];

    state.messages.forEach((m) => {
      const row = document.createElement('div');
      row.className = `msg-row ${m.sender}`;

      const bubble = document.createElement('div');
      bubble.className = 'msg-bubble';
      bubble.title = state.lang === 'fa' ? 'برای ری‌اکشن کلیک کنید' : 'Click to react';

      if (m.type === 'voice') {
        const playing = state.playingVoiceId === m.id;
        const wrap = document.createElement('div');
        wrap.className = `voice-note${playing ? ' playing' : ''}`;

        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'voice-play-btn';
        btn.setAttribute('aria-label', playing ? 'Pause voice note' : 'Play voice note');
        btn.innerHTML = playing
          ? '<svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>'
          : '<svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor"><polygon points="6 4 20 12 6 20 6 4"/></svg>';
        btn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          state.playingVoiceId = state.playingVoiceId === m.id ? null : m.id;
          renderChat();
        });

        const bars = document.createElement('div');
        bars.className = 'wave-bars';
        heights.forEach((h, idx) => {
          const s = document.createElement('span');
          s.style.height = `${h}px`;
          s.style.animationDelay = `${(idx % 5) * 0.09}s`;
          bars.appendChild(s);
        });

        const dur = document.createElement('span');
        dur.className = 'mono';
        dur.style.fontSize = '11.5px';
        dur.style.color = 'var(--text-2)';
        dur.textContent = m.duration;

        wrap.append(btn, bars, dur);
        bubble.appendChild(wrap);
      } else {
        bubble.dir = rtlRegex.test(m.text) ? 'rtl' : 'ltr';
        bubble.textContent = m.text;
      }

      bubble.addEventListener('click', () => {
        m.reactions = m.reactions || [];
        const nextEmoji = quickCycle[m.reactions.length % quickCycle.length];
        if (m.reactions.includes(nextEmoji)) {
          m.reactions = m.reactions.filter((r) => r !== nextEmoji);
        } else {
          m.reactions.push(nextEmoji);
        }
        renderChat();
      });

      row.appendChild(bubble);

      if (m.reactions && m.reactions.length > 0) {
        const reacts = document.createElement('div');
        reacts.className = 'msg-reactions';
        m.reactions.forEach((em) => {
          const pill = document.createElement('span');
          pill.className = 'react-pill';
          pill.textContent = `${em} 1`;
          reacts.appendChild(pill);
        });
        row.appendChild(reacts);
      }

      const meta = document.createElement('div');
      meta.className = 'msg-meta mono';
      meta.textContent = m.sender === 'me' ? `${m.time} ✓✓` : m.time;

      row.appendChild(meta);
      feed.appendChild(row);
    });

    if (state.partnerTyping) {
      const typing = document.createElement('div');
      typing.className = 'typing-row';
      typing.innerHTML = '<span class="typing-dot"></span><span class="typing-dot"></span><span class="typing-dot"></span>';
      feed.appendChild(typing);
    }

    feed.scrollTop = feed.scrollHeight;
  }

  function renderProxies() {
    const list = $('proxy-list');
    list.innerHTML = '';
    state.proxies.forEach((p) => {
      const item = document.createElement('div');
      item.className = `proxy-item${state.activeProxyId === p.id ? ' active' : ''}`;
      item.innerHTML = `
        <div style="display:flex;align-items:center;gap:10px;">
          <span class="proxy-tag">${p.type}</span>
          <span class="mono" style="font-size:13px;">${p.addr}</span>
        </div>
        <span class="ping-badge">${p.ping}</span>
      `;
      item.addEventListener('click', () => {
        state.activeProxyId = p.id;
        $('active-route-label').textContent = `${p.type} · ${p.ping}`;
        renderProxies();
        showToast(`${i18n[state.lang].toast_route} ${p.type} (${p.ping})`);
      });
      list.appendChild(item);
    });
  }

  function renderFaq() {
    const list = $('faq-list');
    list.innerHTML = '';
    i18n[state.lang].faqs.forEach((item, idx) => {
      const el = document.createElement('div');
      el.className = `faq-item${idx === 0 ? ' open' : ''}`;
      el.innerHTML = `
        <button class="faq-q" type="button">
          <span>${item.q}</span>
          <svg class="faq-chevron" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="6 9 12 15 18 9"/></svg>
        </button>
        <div class="faq-a"><div class="faq-a-inner">${item.a}</div></div>
      `;
      const body = el.querySelector('.faq-a');
      if (idx === 0) body.style.maxHeight = '260px';
      el.querySelector('.faq-q').addEventListener('click', () => {
        const isOpen = el.classList.toggle('open');
        body.style.maxHeight = isOpen ? `${body.scrollHeight + 24}px` : '0px';
      });
      list.appendChild(el);
    });
  }

  function escapeHtml(str) {
    return String(str || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function formatInlineMd(text) {
    let s = escapeHtml(text);
    // Strip any markdown links pointing to GitHub or bare github.com URLs
    s = s.replace(/\[([^\]]+)\]\(https?:\/\/github\.com[^)]*\)/gi, '$1');
    s = s.replace(/https?:\/\/github\.com\S*/gi, '');
    s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    s = s.replace(/`([^`]+)`/g, '<code class="rn-inline-code">$1</code>');
    return s.trim();
  }

  function renderReleaseNotes(raw) {
    const container = $('modal-body');
    if (!container) return;
    const cleaned = String(raw || '')
      .replace(/\r\n/g, '\n')
      .split('\n')
      .filter((line) => !/full\s+changelog/i.test(line) && !/github\.com\//i.test(line))
      .join('\n')
      .trim();

    if (!cleaned) {
      container.innerHTML = '<p class="rn-p">Official Windows x64 release.</p>';
      return;
    }

    const blocks = [];
    const lines = cleaned.split('\n');
    let i = 0;
    while (i < lines.length) {
      const line = lines[i].trim();
      if (!line) { i++; continue; }

      // Fenced code block (e.g. SHA-256)
      if (line.startsWith('```')) {
        const codeLines = [];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.push(lines[i]);
          i++;
        }
        i++; // skip closing fence
        const codeText = codeLines.join('\n').trim();
        if (codeText) {
          const safeCode = escapeHtml(codeText);
          const copyLbl = state.lang === 'fa' ? 'کپی' : 'Copy';
          blocks.push(
            `<div class="rn-code-wrap"><button type="button" class="rn-copy-btn" data-copy="${safeCode}">${copyLbl}</button><pre>${safeCode}</pre></div>`
          );
        }
        continue;
      }

      // Headings
      if (line.startsWith('### ')) {
        blocks.push(`<h4 class="rn-h3">${formatInlineMd(line.slice(4))}</h4>`);
        i++;
        continue;
      }
      if (line.startsWith('## ')) {
        blocks.push(`<h3 class="rn-h2">${formatInlineMd(line.slice(3))}</h3>`);
        i++;
        continue;
      }

      // Bullet lists
      if (/^[-*•]\s+/.test(line)) {
        const items = [];
        while (i < lines.length && /^[-*•]\s+/.test(lines[i].trim())) {
          const itemTxt = formatInlineMd(lines[i].trim().replace(/^[-*•]\s+/, ''));
          if (itemTxt) items.push(`<li>${itemTxt}</li>`);
          i++;
        }
        if (items.length) blocks.push(`<ul class="rn-list">${items.join('')}</ul>`);
        continue;
      }

      // Plain paragraph
      const pTxt = formatInlineMd(line);
      if (pTxt) blocks.push(`<p class="rn-p">${pTxt}</p>`);
      i++;
    }

    container.innerHTML = blocks.join('');
    container.querySelectorAll('.rn-copy-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        const val = btn.getAttribute('data-copy') || '';
        navigator.clipboard?.writeText(val).then(() => {
          btn.textContent = state.lang === 'fa' ? 'کپی شد' : 'Copied';
          setTimeout(() => { btn.textContent = state.lang === 'fa' ? 'کپی' : 'Copy'; }, 1600);
        }).catch(() => {});
      });
    });
  }

  function applyReleaseInfo() {
    const { tag, url, assetName, body } = state.release;
    if ($('nav-version')) $('nav-version').textContent = tag;
    if ($('release-meta')) $('release-meta').textContent = `${tag} · ${assetName}`;
    ['nav-download', 'hero-download', 'bottom-download'].forEach((id) => {
      const el = $(id);
      if (el) el.href = url;
    });
    if ($('modal-title')) $('modal-title').textContent = `BBBL ${tag}`;
    renderReleaseNotes(body);
  }

  async function fetchLatestRelease() {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 5000);
    try {
      const res = await fetch(`${RELEASE_MANIFEST}?v=${Date.now()}`, {
        cache: 'no-store',
        headers: { 'Cache-Control': 'no-cache, no-store, must-revalidate', Pragma: 'no-cache' },
        signal: ctrl.signal,
      });
      if (!res.ok) return;
      const data = await res.json();
      const tag = data.tag || FALLBACK_VERSION;
      const sizeMb = data.size ? `${(data.size / (1024 * 1024)).toFixed(1)} MB` : '';
      const name = data.assetName || 'Setup-x64.exe';
      state.release = {
        tag,
        url: data.downloadUrl || RELEASES_URL,
        assetName: sizeMb ? `${name} (${sizeMb})` : name,
        body: (data.body || '').trim() || state.release.body,
      };
      applyReleaseInfo();
    } catch (_) {
      // Keep fallback cleanly
    } finally {
      clearTimeout(timer);
    }
  }

  function wireEvents() {
    // Segmented language toggle
    document.querySelectorAll('#lang-segmented .lang-opt').forEach((btn) => {
      btn.addEventListener('click', () => switchLanguage(btn.dataset.setLang));
    });

    // Sliding preview tabs (smooth OUT -> swap -> IN)
    const tabsWrap = $('preview-tabs');
    let tabTimer = null;
    document.querySelectorAll('.preview-tab').forEach((btn) => {
      btn.addEventListener('click', () => {
        if (state.tab === btn.dataset.tab) return;
        const outgoing = state.tab === 'chat' ? $('panel-chat') : $('panel-proxy');
        const incoming = btn.dataset.tab === 'chat' ? $('panel-chat') : $('panel-proxy');
        state.tab = btn.dataset.tab;
        if (tabsWrap) tabsWrap.dataset.tab = state.tab;
        document.querySelectorAll('.preview-tab').forEach((b) => b.classList.toggle('active', b === btn));
        clearTimeout(tabTimer);
        if (outgoing) outgoing.classList.add('panel-out');
        tabTimer = setTimeout(() => {
          if (outgoing) {
            outgoing.style.display = 'none';
            outgoing.classList.remove('panel-out');
          }
          if (incoming) {
            incoming.classList.add('panel-out');
            incoming.style.display = 'flex';
            requestAnimationFrame(() => {
              requestAnimationFrame(() => incoming.classList.remove('panel-out'));
            });
          }
        }, 160);
      });
    });

    // Status pills
    document.querySelectorAll('#status-switcher .status-pill-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        state.status = btn.dataset.status;
        document.querySelectorAll('#status-switcher .status-pill-btn').forEach((b) => b.classList.toggle('active', b === btn));
        const dot = $('self-status-dot');
        dot.className = `status-dot status-${state.status}`;
        const label = i18n[state.lang].status_labels[state.status];
        $('self-status-text').textContent = label;
        showToast(`${i18n[state.lang].toast_status} ${label}`);
      });
    });

    // Live interactive chat + simulated partner typing reply
    $('chat-form').addEventListener('submit', (e) => {
      e.preventDefault();
      const input = $('chat-input');
      const val = input.value.trim();
      if (!val) return;
      const now = new Date();
      const hh = String(now.getHours()).padStart(2, '0');
      const mm = String(now.getMinutes()).padStart(2, '0');
      state.messages.push({ id: `m${Date.now()}`, sender: 'me', type: 'text', text: val, time: `${hh}:${mm}`, reactions: [] });
      input.value = '';
      state.partnerTyping = true;
      renderChat();

      const isFa = rtlRegex.test(val) || state.lang === 'fa';
      setTimeout(() => {
        state.partnerTyping = false;
        state.messages.push({
          id: `r${Date.now()}`,
          sender: 'peer',
          type: 'text',
          text: isFa ? 'عالیه! الان آنلاینم ⚡' : 'Got it! Ready when you are ⚡',
          time: `${hh}:${mm}`,
          reactions: ['👍'],
        });
        renderChat();
      }, 850);
    });

    // Spotlight mouse tracking on bento cards
    document.querySelectorAll('.bento-card').forEach((card) => {
      card.addEventListener('mousemove', (e) => {
        const rect = card.getBoundingClientRect();
        card.style.setProperty('--mx', `${e.clientX - rect.left}px`);
        card.style.setProperty('--my', `${e.clientY - rect.top}px`);
      });
    });

    // Top scroll progress bar
    const progressEl = $('scroll-progress');
    window.addEventListener('scroll', () => {
      const max = document.documentElement.scrollHeight - window.innerHeight;
      const pct = max > 0 ? Math.min(1, Math.max(0, window.scrollY / max)) : 0;
      if (progressEl) progressEl.style.transform = `scaleX(${pct})`;
    }, { passive: true });

    // Modal controls
    const modal = $('changelog-modal');
    $('open-changelog')?.addEventListener('click', () => modal.classList.add('open'));
    $('hero-notes-btn')?.addEventListener('click', () => modal.classList.add('open'));
    $('close-changelog').addEventListener('click', () => modal.classList.remove('open'));
    modal.addEventListener('click', (e) => {
      if (e.target === modal) modal.classList.remove('open');
    });
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') modal.classList.remove('open');
    });

    // Scroll reveal observer (smooth IN when entering, smooth OUT when leaving)
    const io = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add('visible');
          } else {
            entry.target.classList.remove('visible');
          }
        });
      },
      { threshold: 0.08, rootMargin: '0px 0px -4% 0px' }
    );
    document.querySelectorAll('.reveal').forEach((el) => io.observe(el));
  }

  // Dismiss initial preloader once bundled fonts are ready
  (function hideLoaderWhenReady() {
    const loader = $('page-loader');
    if (!loader) return;
    let done = false;
    const dismiss = () => {
      if (done) return;
      done = true;
      loader.classList.add('hidden');
      setTimeout(() => loader.remove(), 420);
    };
    if (document.fonts && document.fonts.load) {
      Promise.allSettled([
        document.fonts.load('400 16px "Inter"'),
        document.fonts.load('500 16px "Inter"'),
        document.fonts.load('600 16px "Inter"'),
        document.fonts.load('700 16px "Inter"'),
        document.fonts.load('400 16px "Vazirmatn"'),
        document.fonts.load('500 16px "Vazirmatn"'),
        document.fonts.load('600 16px "Vazirmatn"'),
        document.fonts.load('700 16px "Vazirmatn"'),
        document.fonts.load('400 16px "JetBrainsMono"'),
        document.fonts.load('700 16px "JetBrainsMono"'),
        document.fonts.ready,
      ]).then(() => setTimeout(dismiss, 100)).catch(dismiss);
    } else if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(() => setTimeout(dismiss, 100)).catch(dismiss);
    }
    setTimeout(dismiss, 2000);
  })();

  // Boot
  applyTranslations();
  applyReleaseInfo();
  renderChat();
  renderProxies();
  wireEvents();
  fetchLatestRelease();
})();
