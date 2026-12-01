import Foundation

/// Generates the DOM automation JavaScript executed on YouTube tabs via Apple Events.
enum YouTubeScript {
    static func makeJavaScript(for action: BridgeAction) -> String {
        let actionName = action.rawValue
        return """
        (() => {
          const ACTION = '\(actionName)';
          const CARD_SEL = 'ytd-rich-item-renderer, ytd-compact-video-renderer, ytd-video-renderer, ytd-grid-video-renderer, yt-lockup-view-model, ytd-reel-item-renderer, ytm-shorts-lockup-view-model, ytm-shorts-lockup-view-model-v2';
          const MENU_BTN_SEL = [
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

          const state = window.__tyniState || (window.__tyniState = {
            busy: false,
            lastActionAt: 0,
            pointerMovedSinceZap: true,
            lastZapX: -1,
            lastZapY: -1,
            lastZappedCard: null,
            listenersInstalled: false,
            zapMode: false,
            zapModeTimer: null,
            zapClickListenersInstalled: false,
            internalClick: false,
            zapClickPendingUntil: 0,
            zapPendingCard: null
          });

          const resolveCard = (el, clientX, clientY) => {
            if (el && el.nodeType === 3) el = el.parentElement;
            if (!el || !el.closest) return null;
            const direct = el.closest(CARD_SEL);
            if (direct) return direct;
            if (typeof clientX === 'number' && typeof clientY === 'number' && (clientX !== 0 || clientY !== 0) && document.elementsFromPoint) {
              for (const node of document.elementsFromPoint(clientX, clientY)) {
                const hit = node && node.closest ? node.closest(CARD_SEL) : null;
                if (hit) return hit;
              }
            }
            const preview = el.closest('ytd-video-preview, #video-preview');
            if (!preview) return null;
            if (preview.getBoundingClientRect) {
              const pr = preview.getBoundingClientRect();
              if (pr.width > 0 && pr.height > 0) {
                const cx = pr.left + pr.width / 2;
                const cy = pr.top + pr.height / 2;
                for (const c of document.querySelectorAll(CARD_SEL)) {
                  const r = c.getBoundingClientRect();
                  if (r.width > 0 && r.height > 0 && cx >= r.left && cx <= r.right && cy >= r.top && cy <= r.bottom) {
                    return c;
                  }
                }
              }
            }
            const link = preview.querySelector('a[href*="/watch"], a[href*="/shorts/"]');
            if (link) {
              const m = (link.getAttribute('href') || '').match(new RegExp('(?:v=|/shorts/)([A-Za-z0-9_-]{6,})'));
              if (m) {
                for (const c of document.querySelectorAll(CARD_SEL)) {
                  if (c.querySelector(`a[href*="${m[1]}"]`)) return c;
                }
              }
            }
            return null;
          };

          const setZapMode = (enabled) => {
            state.zapMode = enabled;
            if (state.zapModeTimer) {
              clearTimeout(state.zapModeTimer);
              state.zapModeTimer = null;
            }
            const existingStyle = document.getElementById('tyni-zap-mode-style');
            if (enabled) {
              if (!existingStyle) {
                const s = document.createElement('style');
                s.id = 'tyni-zap-mode-style';
                const hoverRules = CARD_SEL.split(', ').map((x) => `${x}:hover`).join(', ');
                s.textContent = `${hoverRules}, ytd-video-preview { cursor: crosshair !important; outline: 2px solid rgba(255, 59, 48, 0.78) !important; outline-offset: 2px !important; border-radius: 12px !important; }`;
                document.documentElement.appendChild(s);
              }
              state.zapModeTimer = setTimeout(() => setZapMode(false), 15000);
            } else if (existingStyle) {
              existingStyle.remove();
            }
          };

          const zapCard = (card, targetAction, bypassMoveGuard) => {
            const now = Date.now();
            if (state.busy || (now - state.lastActionAt) < 140) {
              return 'busy';
            }
            if (!bypassMoveGuard && !state.pointerMovedSinceZap && (now - state.lastActionAt) < 450 && state.zapOriginX >= 0) {
              return 'move_cursor_first';
            }
            if (!card || card === state.lastZappedCard) return 'no_hovered_card';

            const menuBtn = card.querySelector(MENU_BTN_SEL);
            if (!menuBtn) return 'no_menu_button';

            state.busy = true;
            state.lastActionAt = now;
            state.pointerMovedSinceZap = false;
            state.zapOriginX = state.lastZapX;
            state.zapOriginY = state.lastZapY;
            state.lastZappedCard = card;

            let hideStyle = document.getElementById('tyni-hide-menu');
            if (!hideStyle) {
              hideStyle = document.createElement('style');
              hideStyle.id = 'tyni-hide-menu';
              hideStyle.textContent = 'ytd-popup-container tp-yt-iron-dropdown { opacity: 0 !important; pointer-events: none !important; transition: none !important; }';
              document.documentElement.appendChild(hideStyle);
            }

            card.style.transition = 'opacity 100ms ease-out';
            card.style.opacity = '0.25';

            const findMenuItem = () => {
              const container = document.querySelector('ytd-popup-container') || document;
              const items = container.querySelectorAll('ytd-menu-service-item-renderer, tp-yt-paper-item, yt-list-item-view-model');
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

                if (targetAction === 'dont_recommend_channel') {
                  if (icon === 'DO_NOT_DISTURB_ON' || icon === 'REMOVE_CIRCLE_OUTLINE' || icon === 'BLOCK' || icon === 'HIDE_SOURCE') {
                    return item;
                  }
                } else {
                  if (icon === 'NOT_INTERESTED') {
                    return item;
                  }
                }

                const txt = (item.innerText || item.textContent || '').trim().toLowerCase();
                if (targetAction === 'dont_recommend_channel') {
                  if (txt.includes("don't recommend channel") || txt.includes('dont recommend channel')) return item;
                } else {
                  if (txt.includes('not interested')) return item;
                }
              }
              return null;
            };

            let observer = null;
            let timeoutId = null;
            const cleanup = (succeeded) => {
              if (observer) { observer.disconnect(); observer = null; }
              if (timeoutId) { clearTimeout(timeoutId); timeoutId = null; }
              state.busy = false;
              if (!succeeded) {
                if (state.lastZappedCard === card) state.lastZappedCard = null;
                card.style.opacity = '';
                state.pointerMovedSinceZap = true;
              }
              setTimeout(() => {
                const s = document.getElementById('tyni-hide-menu');
                if (s) s.remove();
              }, 60);
            };

            const safeClick = (el) => {
              state.internalClick = true;
              try {
                el.click();
              } finally {
                state.internalClick = false;
              }
            };

            const tryClick = () => {
              const item = findMenuItem();
              if (item) {
                safeClick(item);
                cleanup(true);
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
              }, 600);
            }
            return 'ok';
          };

          if (!state.zapClickListenersInstalled) {
            state.zapClickListenersInstalled = true;
            const intercept = (e) => {
              if (state.internalClick) return;
              const pending = state.zapClickPendingUntil && Date.now() < state.zapClickPendingUntil;
              if (!state.zapMode && !pending) return;
              const card = resolveCard(e.target, e.clientX, e.clientY) || (pending ? state.zapPendingCard : null);
              if (!card) return;
              e.preventDefault();
              e.stopPropagation();
              e.stopImmediatePropagation();
              if (e.type === 'pointerdown' || e.type === 'mousedown') {
                state.zapClickPendingUntil = Date.now() + 1000;
                state.zapPendingCard = card;
              } else if (e.type === 'click') {
                state.zapClickPendingUntil = 0;
                state.zapPendingCard = null;
                zapCard(card, 'not_interested', true);
              }
            };
            for (const evt of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'contextmenu', 'auxclick', 'click']) {
              window.addEventListener(evt, intercept, true);
            }
          }

          if (!state.listenersInstalled) {
            state.listenersInstalled = true;
            document.addEventListener('pointermove', (e) => {
              state.lastZapX = e.clientX;
              state.lastZapY = e.clientY;
              if (!state.pointerMovedSinceZap) {
                if (state.zapOriginX === undefined || Math.hypot(e.clientX - state.zapOriginX, e.clientY - state.zapOriginY) > 4) {
                  state.pointerMovedSinceZap = true;
                }
              }
            }, { passive: true, capture: true });
          }

          if (ACTION === 'enter_zap_mode') {
            setZapMode(true);
            return 'zap_mode_on';
          }
          if (ACTION === 'exit_zap_mode') {
            setZapMode(false);
            return 'zap_mode_off';
          }

          const ae = document.activeElement;
          if (ae && (
            ae.tagName === 'INPUT' ||
            ae.tagName === 'TEXTAREA' ||
            ae.tagName === 'SELECT' ||
            ae.isContentEditable ||
            (ae.closest && ae.closest('[contenteditable="true"], [contenteditable=""], ytd-commentbox, #search-input'))
          )) {
            return 'typing_field';
          }

          if (ACTION === 'undo') {
            const findUndoButton = (root) => {
              if (!root) return null;
              const btns = root.querySelectorAll('button, yt-button-renderer button, tp-yt-paper-button');
              for (const b of btns) {
                const t = (b.innerText || b.textContent || b.getAttribute('aria-label') || '').trim().toLowerCase();
                if (t.includes('undo')) return b;
              }
              return root.querySelector('ytd-dismissed-notification-renderer button, #dismissed button');
            };
            let undoBtn = (state.lastZappedCard && state.lastZappedCard.isConnected !== false)
              ? findUndoButton(state.lastZappedCard)
              : null;
            if (!undoBtn) {
              const fallbackScope = document.querySelector('ytd-dismissed-notification-renderer, [is-dismissed], tp-yt-paper-toast');
              undoBtn = findUndoButton(fallbackScope);
            }
            if (!undoBtn) return 'nothing_to_undo';
            undoBtn.click();
            if (state.lastZappedCard) state.lastZappedCard.style.opacity = '';
            state.lastZappedCard = null;
            state.pointerMovedSinceZap = true;
            return 'undone';
          }

          const hovered = Array.from(document.querySelectorAll(':hover')).pop();
          return zapCard(resolveCard(hovered), ACTION, false);
        })();
        """
    }
}
