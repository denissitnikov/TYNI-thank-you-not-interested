// ==UserScript==
// @name         TYNI — Native macOS Not Interested Bridge
// @namespace    https://local.tyni
// @version      2.0.0
// @description  Connects any browser's YouTube tab to TYNI.app (😡) for fast, guarded "Not interested", "Don't recommend channel", and "Undo"
// @match        https://www.youtube.com/*
// @grant        none
// @run-at       document-idle
// ==/UserScript==

(() => {
  'use strict';

  const WS_URL = 'ws://127.0.0.1:48912';
  const CARD_SELECTOR = [
    'ytd-rich-item-renderer',
    'ytd-compact-video-renderer',
    'ytd-video-renderer',
    'ytd-grid-video-renderer',
    'yt-lockup-view-model',
    'ytd-reel-item-renderer',
    'ytm-shorts-lockup-view-model',
    'ytm-shorts-lockup-view-model-v2'
  ].join(', ');

  const MENU_BTN_SELECTOR = [
    'button[aria-label*="Action menu"]',
    'button[aria-label*="More actions"]',
    'ytd-menu-renderer button[aria-label]',
    'ytd-menu-renderer yt-icon-button#button',
    '.yt-lockup-metadata-view-model__menu-button button',
    'yt-lockup-view-model button[aria-haspopup="menu"]',
    'ytd-reel-item-renderer #menu button',
    'ytm-shorts-lockup-view-model button[aria-haspopup="menu"]',
    '.shortsLockupViewModelHostOutsideMetadataMenu button',
    '#menu ytd-menu-renderer button'
  ].join(', ');

  let hoveredCard = null;
  let lastZappedCard = null;
  let pointerMovedSinceZap = true;
  let lastPointerX = -1;
  let lastPointerY = -1;
  let zapOriginX = -1;
  let zapOriginY = -1;
  let busy = false;
  let lastActionAt = 0;

  let ws = null;
  let reconnectTimer = null;
  let zapMode = false;
  let zapModeTimer = null;
  let internalClick = false;
  let zapClickPendingUntil = 0;
  let zapPendingCard = null;

  function setZapMode(enabled) {
    zapMode = enabled;
    if (zapModeTimer) {
      clearTimeout(zapModeTimer);
      zapModeTimer = null;
    }
    const existingStyle = document.getElementById('tyni-zap-mode-style');
    if (enabled) {
      if (!existingStyle) {
        const s = document.createElement('style');
        s.id = 'tyni-zap-mode-style';
        const hoverRules = CARD_SELECTOR.split(', ').map((x) => `${x}:hover`).join(', ');
        s.textContent = `${hoverRules}, ytd-video-preview { cursor: crosshair !important; outline: 2px solid rgba(255, 59, 48, 0.78) !important; outline-offset: 2px !important; border-radius: 12px !important; }`;
        document.documentElement.appendChild(s);
      }
      zapModeTimer = setTimeout(() => setZapMode(false), 15000);
    } else if (existingStyle) {
      existingStyle.remove();
    }
  }

  const interceptZapClick = (e) => {
    if (internalClick) return;
    const pending = zapClickPendingUntil && Date.now() < zapClickPendingUntil;
    if (!zapMode && !pending) return;
    const card = findCard(e.target, e.clientX, e.clientY) || (pending ? zapPendingCard : null);
    if (!card) return;
    e.preventDefault();
    e.stopPropagation();
    e.stopImmediatePropagation();
    if (e.type === 'pointerdown' || e.type === 'mousedown') {
      zapClickPendingUntil = Date.now() + 1000;
      zapPendingCard = card;
    } else if (e.type === 'click') {
      zapClickPendingUntil = 0;
      zapPendingCard = null;
      executeActionOnCard(card, 'not_interested', true);
    }
  };
  for (const evt of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'contextmenu', 'auxclick', 'click']) {
    window.addEventListener(evt, interceptZapClick, true);
  }

  // Inject minimal styles for the optional 😡 hover badge
  const style = document.createElement('style');
  style.textContent = `
    .tyni-btn {
      position: absolute;
      top: 8px;
      left: 8px;
      z-index: 9999;
      width: 28px;
      height: 28px;
      border-radius: 50%;
      border: none;
      background: rgba(20, 20, 20, 0.85);
      color: #fff;
      font-size: 16px;
      line-height: 28px;
      text-align: center;
      cursor: pointer;
      opacity: 0;
      transition: opacity 0.12s ease, transform 0.12s ease;
      pointer-events: auto;
      box-shadow: 0 2px 6px rgba(0,0,0,0.4);
    }
    .tyni-host:hover .tyni-btn {
      opacity: 1;
    }
    .tyni-btn:hover {
      transform: scale(1.15);
      background: rgba(200, 30, 30, 0.95);
    }
  `;
  document.documentElement.appendChild(style);

  function isTypingField() {
    const ae = document.activeElement;
    if (!ae) return false;
    return (
      ae.tagName === 'INPUT' ||
      ae.tagName === 'TEXTAREA' ||
      ae.tagName === 'SELECT' ||
      ae.isContentEditable ||
      Boolean(ae.closest && ae.closest('[contenteditable="true"], [contenteditable=""], ytd-commentbox, #search-input'))
    );
  }

  function findCard(target, clientX, clientY) {
    if (target && target.nodeType === 3) target = target.parentElement;
    if (!target || !target.closest) return null;
    const direct = target.closest(CARD_SELECTOR);
    if (direct) return direct;
    if (typeof clientX === 'number' && typeof clientY === 'number' && (clientX !== 0 || clientY !== 0) && document.elementsFromPoint) {
      for (const node of document.elementsFromPoint(clientX, clientY)) {
        const hit = node && node.closest ? node.closest(CARD_SELECTOR) : null;
        if (hit) return hit;
      }
    }
    const preview = target.closest('ytd-video-preview, #video-preview');
    if (!preview) return null;
    if (preview.getBoundingClientRect) {
      const pr = preview.getBoundingClientRect();
      if (pr.width > 0 && pr.height > 0) {
        const cx = pr.left + pr.width / 2;
        const cy = pr.top + pr.height / 2;
        for (const c of document.querySelectorAll(CARD_SELECTOR)) {
          const r = c.getBoundingClientRect();
          if (r.width > 0 && r.height > 0 && cx >= r.left && cx <= r.right && cy >= r.top && cy <= r.bottom) {
            return c;
          }
        }
      }
    }
    const link = preview.querySelector('a[href*="/watch"], a[href*="/shorts/"]');
    if (link) {
      const m = (link.getAttribute('href') || '').match(/(?:v=|\/shorts\/)([A-Za-z0-9_-]{6,})/);
      if (m) {
        for (const c of document.querySelectorAll(CARD_SELECTOR)) {
          if (c.querySelector(`a[href*="${m[1]}"]`)) return c;
        }
      }
    }
    return null;
  }

  function ensureButton(card) {
    if (!card || card.dataset.tyniAttached) return;
    const thumb = card.querySelector('ytd-thumbnail, yt-thumbnail-view-model, #thumbnail');
    if (!thumb) return;

    card.dataset.tyniAttached = '1';
    if (getComputedStyle(thumb).position === 'static') {
      thumb.style.position = 'relative';
    }
    thumb.classList.add('tyni-host');

    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'tyni-btn';
    btn.textContent = '😡';
    btn.title = 'Not interested (⌃⌥X) • Shift+Click: Don\'t recommend channel (⌃⌥D ×2)';
    btn.addEventListener('click', (e) => {
      e.preventDefault();
      e.stopPropagation();
      const action = e.shiftKey ? 'dont_recommend_channel' : 'not_interested';
      executeActionOnCard(card, action, true);
    });
    thumb.appendChild(btn);
  }

  document.addEventListener('pointermove', (e) => {
    lastPointerX = e.clientX;
    lastPointerY = e.clientY;
    if (!pointerMovedSinceZap && Math.hypot(e.clientX - zapOriginX, e.clientY - zapOriginY) > 4) {
      pointerMovedSinceZap = true;
    }
  }, { passive: true, capture: true });

  document.addEventListener('pointerover', (e) => {
    const card = findCard(e.target);
    if (card && card !== lastZappedCard) {
      hoveredCard = card;
      ensureButton(card);
    } else if (!card) {
      hoveredCard = null;
    }
  }, { passive: true });

  document.addEventListener('pointerleave', (e) => {
    if (e.target === document.documentElement) {
      hoveredCard = null;
    }
  }, { passive: true });

  function findMenuButton(card) {
    return card.querySelector(MENU_BTN_SELECTOR);
  }

  function findMenuItem(action) {
    const container = document.querySelector('ytd-popup-container') || document;
    const items = container.querySelectorAll(
      'ytd-menu-service-item-renderer, tp-yt-paper-item, yt-list-item-view-model'
    );
    for (const item of items) {
      const dd = item.closest && item.closest('tp-yt-iron-dropdown');
      if (dd && ((dd.getAttribute && dd.getAttribute('aria-hidden') === 'true') || (dd.style && dd.style.display === 'none'))) {
        continue;
      }
      const data = item.data || (item.__data && item.__data.data) || null;
      const iconType = (data && data.icon && data.icon.iconType) || '';
      const iconEl = item.querySelector('yt-icon');
      const iconAttr = (iconEl && (iconEl.getAttribute('icon') || (iconEl.__data && iconEl.__data.icon))) || '';
      const icon = (iconType || iconAttr || '').toUpperCase();

      if (action === 'dont_recommend_channel') {
        if (icon === 'DO_NOT_DISTURB_ON' || icon === 'REMOVE_CIRCLE_OUTLINE' || icon === 'BLOCK' || icon === 'HIDE_SOURCE') {
          return item;
        }
      } else {
        if (icon === 'NOT_INTERESTED') {
          return item;
        }
      }

      const text = (item.innerText || item.textContent || '').trim().toLowerCase();
      if (action === 'dont_recommend_channel') {
        if (text.includes("don't recommend channel") || text.includes('dont recommend channel')) return item;
      } else {
        if (text.includes('not interested')) return item;
      }
    }
    return null;
  }

  function executeUndo() {
    const findUndoButton = (root) => {
      if (!root) return null;
      const btns = root.querySelectorAll('button, yt-button-renderer button, tp-yt-paper-button');
      for (const b of btns) {
        const t = (b.innerText || b.textContent || b.getAttribute('aria-label') || '').trim().toLowerCase();
        if (t.includes('undo')) return b;
      }
      return root.querySelector('ytd-dismissed-notification-renderer button, #dismissed button');
    };
    let undoBtn = (lastZappedCard && lastZappedCard.isConnected !== false)
      ? findUndoButton(lastZappedCard)
      : null;
    if (!undoBtn) {
      const fallbackScope = document.querySelector('ytd-dismissed-notification-renderer, [is-dismissed], tp-yt-paper-toast');
      undoBtn = findUndoButton(fallbackScope);
    }
    if (!undoBtn) {
      sendResponse({ status: 'error', action: 'undo', detail: 'nothing_to_undo' });
      return;
    }
    undoBtn.click();
    if (lastZappedCard) lastZappedCard.style.opacity = '';
    lastZappedCard = null;
    pointerMovedSinceZap = true;
    sendResponse({ status: 'ok', action: 'undo' });
  }

  function executeActionOnCard(card, action, bypassPointerGuard = false) {
    const now = Date.now();
    if (busy || (now - lastActionAt) < 140) {
      sendResponse({ status: 'error', action, detail: 'busy' });
      return false;
    }
    if (!bypassPointerGuard && !pointerMovedSinceZap && (now - lastActionAt) < 450 && zapOriginX >= 0) {
      sendResponse({ status: 'error', action, detail: 'move_cursor_first' });
      return false;
    }
    if (!card) {
      sendResponse({ status: 'error', action, detail: 'no_hovered_card' });
      return false;
    }
    const menuBtn = findMenuButton(card);
    if (!menuBtn) {
      sendResponse({ status: 'error', action, detail: 'no_menu_button' });
      return false;
    }

    busy = true;
    lastActionAt = now;
    pointerMovedSinceZap = false;
    zapOriginX = lastPointerX;
    zapOriginY = lastPointerY;
    lastZappedCard = card;
    hoveredCard = null;

    let hideStyle = document.getElementById('tyni-hide-menu');
    if (!hideStyle) {
      hideStyle = document.createElement('style');
      hideStyle.id = 'tyni-hide-menu';
      hideStyle.textContent = 'ytd-popup-container tp-yt-iron-dropdown { opacity: 0 !important; pointer-events: none !important; transition: none !important; }';
      document.documentElement.appendChild(hideStyle);
    }

    card.style.transition = 'opacity 100ms ease-out';
    card.style.opacity = '0.25';

    let observer = null;
    let timeoutId = null;

    const cleanup = (succeeded) => {
      if (observer) { observer.disconnect(); observer = null; }
      if (timeoutId) { clearTimeout(timeoutId); timeoutId = null; }
      busy = false;
      if (!succeeded) {
        if (lastZappedCard === card) lastZappedCard = null;
        card.style.opacity = '';
        pointerMovedSinceZap = true;
      }
      setTimeout(() => {
        const s = document.getElementById('tyni-hide-menu');
        if (s) s.remove();
      }, 60);
    };

    const safeClick = (el) => {
      internalClick = true;
      try {
        el.click();
      } finally {
        internalClick = false;
      }
    };

    const tryClick = () => {
      const item = findMenuItem(action);
      if (item) {
        safeClick(item);
        cleanup(true);
        sendResponse({ status: 'ok', action });
        return true;
      }
      return false;
    };

    safeClick(menuBtn);
    if (!tryClick()) {
      const target = document.querySelector('ytd-popup-container') || document.body;
      observer = new MutationObserver(() => {
        tryClick();
      });
      observer.observe(target, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['aria-hidden', 'style', 'hidden']
      });
      timeoutId = setTimeout(() => {
        safeClick(document.body);
        cleanup(false);
        sendResponse({ status: 'error', action, detail: 'menu_item_not_found' });
      }, 600);
    }
    return true;
  }

  function sendResponse(obj) {
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify(obj));
    }
  }

  function connect() {
    if (ws && (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING)) {
      return;
    }
    try {
      ws = new WebSocket(WS_URL);
      ws.onmessage = (event) => {
        let msg;
        try {
          msg = JSON.parse(event.data);
        } catch {
          return;
        }
        if (!msg || !msg.action) return;
        if (msg.action === 'ping') {
          sendResponse({ status: 'ok', action: 'ping' });
          return;
        }
        if (msg.action === 'enter_zap_mode') {
          setZapMode(true);
          return;
        }
        if (msg.action === 'exit_zap_mode') {
          setZapMode(false);
          return;
        }
        if (document.visibilityState !== 'visible') return;
        if (isTypingField()) {
          sendResponse({ status: 'error', action: msg.action, detail: 'typing_field' });
          return;
        }
        if (msg.action === 'undo') {
          executeUndo();
          return;
        }
        const targetCard = hoveredCard || (() => {
          const h = Array.from(document.querySelectorAll(':hover')).pop();
          const c = findCard(h);
          return (c && c !== lastZappedCard) ? c : null;
        })();
        executeActionOnCard(targetCard, msg.action);
      };
      ws.onclose = () => {
        scheduleReconnect();
      };
      ws.onerror = () => {
        ws.close();
      };
    } catch {
      scheduleReconnect();
    }
  }

  function scheduleReconnect() {
    if (reconnectTimer) return;
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null;
      connect();
    }, 3000);
  }

  connect();
})();
