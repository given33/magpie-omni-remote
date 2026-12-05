(() => {
  "use strict";
  if (window.__T3_MOBILE_BRIDGE__) return;
  const post = (type, fields = {}) =>
    window.webkit?.messageHandlers?.t3Mobile?.postMessage({ type, ...fields });
  const root = document.documentElement;
  let previousRoute, previousTheme, currentSocket;
  function route() {
    const fields = { pathname: location.pathname, title: document.title };
    if (JSON.stringify(fields) !== previousRoute) {
      previousRoute = JSON.stringify(fields);
      post("route", fields);
    }
  }
  let colorContext;
  function srgb(color) {
    if (/^#[0-9a-f]{6}$/i.test(color)) return color.toLowerCase();
    colorContext ??= document.createElement("canvas").getContext("2d", {willReadFrequently:true});
    colorContext.clearRect(0, 0, 1, 1);
    colorContext.fillStyle = color;
    colorContext.fillRect(0, 0, 1, 1);
    const [r,g,b] = colorContext.getImageData(0, 0, 1, 1).data;
    return "#" + [r,g,b].map(n => n.toString(16).padStart(2, "0")).join("");
  }
  function theme() {
    const css = getComputedStyle(root),
      bgBase =
        css.getPropertyValue("--background").trim() || css.backgroundColor;
    const fields = {
      dark: root.classList.contains("dark") || css.colorScheme === "dark",
      bgBase: srgb(bgBase),
    };
    if (JSON.stringify(fields) !== previousTheme) {
      previousTheme = JSON.stringify(fields);
      post("theme", fields);
    }
  }
  const ws = window.WebSocket;
  window.WebSocket = new Proxy(ws, {
    construct(target, args, newTarget) {
      const socket = Reflect.construct(target, args, newTarget);
      const url = new URL(socket.url);
      if (url.host === location.host && url.pathname === "/ws") {
        currentSocket = socket;
        post("ws", { state: "connecting" });
        socket.addEventListener("open", () => {
          if (currentSocket === socket) post("ws", { state: "connected" });
        });
        socket.addEventListener("close", () => {
          if (currentSocket === socket) post("ws", { state: "disconnected" });
        });
      }
      return socket;
    },
  });
  const originalFetch = window.fetch;
  window.fetch = async function (...args) {
    const result = await Reflect.apply(originalFetch, this, args);
    if (
      result.status === 401 &&
      new URL(result.url || location.href).origin === location.origin
    )
      post("auth-expired");
    return result;
  };
  for (const method of ["pushState", "replaceState"]) {
    const original = history[method];
    history[method] = function (...args) {
      const r = Reflect.apply(original, this, args);
      route();
      return r;
    };
  }
  addEventListener("popstate", route);
  async function insertDraft(text, options = {}) {
    if (typeof text !== "string" || !text) return false;
    const collapsed = document.querySelector('[data-chat-composer-mobile-collapsed="true"] [data-chat-composer-transition-prompt]');
    if (collapsed) {
      collapsed.click();
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    }
    const selector =
      'textarea:not(:disabled):not([readonly]),input[type="text"]:not(:disabled):not([readonly]),[contenteditable="true"]';
    const el =
      options.composer?.querySelector(selector) ??
      document.activeElement?.closest(selector) ??
      document.querySelector('.ProseMirror[contenteditable="true"]') ??
      document.querySelector(selector);
    if (!el || !el.getBoundingClientRect().width) return false;
    if (options.focus !== false) el.focus({preventScroll:true});
    // Tiptap exposes its Editor on the content DOM. Use a transaction so update,
    // selection, history and React draft persistence see the same change.
    if (el.editor?.view?.dom === el) {
      const view = el.editor.view;
      view.dispatch(view.state.tr.insertText(text).scrollIntoView());
      return true;
    }
    if (el.isContentEditable)
      return document.execCommand("insertText", false, text);
    const start = el.selectionStart ?? el.value.length,
      end = el.selectionEnd ?? start;
    const setter = Object.getOwnPropertyDescriptor(
      el instanceof HTMLTextAreaElement
        ? HTMLTextAreaElement.prototype
        : HTMLInputElement.prototype,
      "value",
    ).set;
    setter.call(el, el.value.slice(0, start) + text + el.value.slice(end));
    el.setSelectionRange(start + text.length, start + text.length);
    el.dispatchEvent(
      new InputEvent("input", {
        bubbles: true,
        inputType: "insertText",
        data: text,
      }),
    );
    return true;
  }
  const drawerSelector = '[data-sidebar="sidebar"][data-mobile="true"]:is([data-open], [data-state="open"])';
  const openDrawer = () => document.querySelector(drawerSelector);
  function toggleSidebar() {
    const el = document.querySelector('[data-sidebar-control] [data-sidebar="trigger"]') ??
        document.querySelector('[data-sidebar="trigger"]');
    el?.click();
    return !!el;
  }
  function fitDrawer(drawer) {
    if (!drawer || !root.hasAttribute('data-t3m-native-nav') || !matchMedia('(max-width: 767px)').matches) return;
    const search = drawer.querySelector('[data-slot="sidebar-input"], input[placeholder], [role="searchbox"]');
    if (!search) return;
    const header = [...drawer.querySelectorAll('[data-slot="sidebar-header"], [data-sidebar="header"], [data-slot="sidebar-group"]')].find(el => el.contains(search));
    if (!header) return;
    const gap = search.getBoundingClientRect().top - drawer.getBoundingClientRect().top - 1;
    if (gap < 8) {
      const padding = parseFloat(getComputedStyle(header).paddingTop) || 0;
      header.style.paddingTop = Math.max(padding, padding + 10 - gap) + 'px';
    }
  }
  function watchDrawer() {
    let reported;
    function report() {
      const drawerOpen = !!openDrawer();
      if (drawerOpen && drawerOpen !== reported) fitDrawer(openDrawer());
      if (drawerOpen === reported) return;
      reported = drawerOpen;
      post("ui", { drawerOpen });
    }
    new MutationObserver(report).observe(document.body, {
      childList: true, subtree: true, attributes: true,
      attributeFilter: ["data-open", "data-state", "data-mobile"],
    });
    report();
  }
  function installDrawerGestures() {
    let swipe;
    const nativePhone = () => root.hasAttribute("data-t3m-native-nav") && matchMedia("(max-width: 767px)").matches;
    addEventListener("touchstart", e => {
      swipe = null;
      if (e.touches.length !== 1 || !nativePhone()) return;
      const { clientX: x, clientY: y } = e.touches[0];
      const drawer = openDrawer();
      if (!drawer && (x > 24 || document.querySelector('[role="dialog"]:is([data-open], [data-state="open"])'))) return;
      if (drawer && !drawer.contains(e.target) && e.target !== drawer.parentElement) return;
      swipe = { x, y, drawer };
    }, { capture: true, passive: true });
    addEventListener("touchmove", e => {
      if (!swipe) return;
      const dx = (e.touches[0].clientX - swipe.x) * (swipe.drawer ? -1 : 1);
      const dy = Math.abs(e.touches[0].clientY - swipe.y);
      if (dy > 10 && dy >= dx) swipe = null;
      else if (dx > 10 && dx > dy * 1.5 && e.cancelable) e.preventDefault();
    }, { capture: true, passive: false });
    addEventListener("touchcancel", () => { swipe = null; }, true);
    addEventListener("touchend", e => {
      const start = swipe;
      swipe = null;
      if (!start || start.drawer !== openDrawer()) return;
      const { clientX, clientY } = e.changedTouches[0];
      const dx = (clientX - start.x) * (start.drawer ? -1 : 1);
      if (dx >= 52 && dx > 1.5 * Math.abs(clientY - start.y)) {
        if (e.cancelable) e.preventDefault();
        toggleSidebar();
      }
    }, { capture: true, passive: false });
    addEventListener("click", e => {
      if (!nativePhone()) return;
      const row = e.target.closest?.("[data-sidebar-row]");
      const drawer = row?.closest(drawerSelector);
      if (!drawer || row.hasAttribute('aria-expanded') || /^(?:shelf:|settled:)/.test(row.getAttribute('data-sidebar-row') || '') ||
          row.closest('[data-testid="sidebar-project-folder"]') ||
          e.target.closest('button,[role="button"],a,[aria-expanded],[aria-haspopup],[role="menuitem"]') !== row) return;
      // Let the host navigate first. A selected row can also be the current route.
      requestAnimationFrame(() => { if (openDrawer() === drawer) toggleSidebar(); });
    }, true);
  }
  let closedViewportHeight = innerHeight, keyboardInset = 0, lastLift = 0, padTimer;
  let scrollOwner, scrollShift = 0, expectedTop = 0;
  function overlayViewport() {
    if (!root.hasAttribute('data-t3m-native-nav')) return;
    const meta = document.querySelector('meta[name="viewport"]');
    if (!meta) return;
    const tokens = (meta.content || '').split(',').map(t => t.trim()).filter(t => t && !/^interactive-widget\s*=/i.test(t));
    const content = [...tokens, 'interactive-widget=overlays-content'].join(', ');
    if (meta.content !== content) meta.content = content;
  }
  function setKeyboard(px, ms) {
    if (!root.hasAttribute('data-t3m-native-nav')) return;
    overlayViewport();
    const requested = Math.max(0, Math.min(innerHeight * 0.78, Number(px) || 0));
    const duration = matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : Math.max(0, Math.min(600, Number(ms) || 0));
    const next = Math.max(0, requested - Math.max(0, closedViewportHeight - innerHeight));
    if (!root.hasAttribute('data-t3m-native-kb')) root.setAttribute('data-t3m-native-kb', 'true');
    clearTimeout(padTimer);
    const scroller = document.querySelector('.messages-timeline-scroll');
    const top = scroller?.scrollTop ?? 0;
    const nearBottom = scroller && scroller.scrollHeight - scroller.clientHeight - top <= 140;
    if (scroller !== scrollOwner || Math.abs(top - expectedTop) > 2) { scrollOwner = scroller; scrollShift = 0; }
    const adjust = delta => {
      if (!scroller?.isConnected) return;
      scroller.scrollTop = Math.max(0, top + delta);
      scrollShift += scroller.scrollTop - top;
      expectedTop = scroller.scrollTop;
    };
    const hero = document.querySelector('[data-chat-composer-overlay="true"].inset-0 [data-chat-composer-stack]');
    // Measure once before writing; add the previous translation to recover resting geometry.
    const needed = hero && next > 2 ? Math.ceil(hero.getBoundingClientRect().bottom + lastLift + 12 - (innerHeight - next)) : 0;
    const lift = hero ? Math.min(next, Math.max(Math.round(next * 0.45), needed)) : next;
    root.style.setProperty('--t3m-kb', next + 'px');
    root.style.setProperty('--t3m-kb-dur', duration + 'ms');
    root.style.setProperty('--t3m-kb-lift', lift + 'px');
    if (next > 2) {
      root.setAttribute('data-t3m-keyboard-open', 'true');
      root.style.setProperty('--t3m-kb-pad', next + 'px');
      if (next > keyboardInset && nearBottom) adjust(next - keyboardInset);
      else if (next < keyboardInset && scrollShift > 0) adjust(-Math.min(keyboardInset - next, scrollShift));
    } else if (next === 0) {
      root.removeAttribute('data-t3m-keyboard-open');
      padTimer = setTimeout(() => {
        if (keyboardInset !== 0) return;
        const currentTop = scroller?.scrollTop;
        root.style.setProperty('--t3m-kb-pad', '0px');
        if (scroller === scrollOwner && Math.abs(currentTop - expectedTop) <= 2) scroller.scrollTop = Math.max(0, currentTop - scrollShift);
        scrollShift = 0;
        expectedTop = scroller?.scrollTop ?? 0;
      }, duration + 50);
    }
    keyboardInset = next;
    lastLift = lift;
    if (requested === 0) closedViewportHeight = Math.max(closedViewportHeight, innerHeight);
  }
  let viewportWidth = innerWidth;
  addEventListener('resize', () => {
    if (innerWidth !== viewportWidth) { closedViewportHeight = innerHeight; viewportWidth = innerWidth; }
    else if (!keyboardInset) closedViewportHeight = Math.max(closedViewportHeight, innerHeight);
  });
  /* t3m-native-voice */
  function nativeVoice() {
    if (!root.hasAttribute('data-t3m-native-nav') || globalThis.__T3_NATIVE_VOICE__ !== 1) return;
    let toastTimer;
    const voice = installMobileVoice({
      post: payload => { const { type, ...fields } = payload; post(type, fields); },
      readOnly: () => false,
      session: () => location.pathname,
      insertDraft,
      showToast(message) {
        let toast = document.getElementById('t3m-voice-toast');
        if (!toast) { toast = document.createElement('div'); toast.id = 't3m-voice-toast'; toast.setAttribute('role', 'status'); document.body.append(toast); }
        toast.textContent = message;
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => toast.remove(), 3000);
      },
      haptic: style => post('haptic', { style }),
    });
    if (!voice) return;
    voice.refresh();
    new MutationObserver(() => voice.refresh()).observe(document.body, { childList: true, subtree: true });
    document.addEventListener('focusin', () => voice.refresh());
    addEventListener('t3mobile:voice', event => voice.receive(event.detail));
  }
  function watchFirstPaint() {
    let sent = false, timer;
    const observer = new MutationObserver(check);
    function painted() {
      if (sent) return;
      sent = true;
      clearTimeout(timer);
      observer.disconnect();
      post('painted');
    }
    function check() { if (document.querySelector('#root [data-slot="sidebar-wrapper"]')) painted(); }
    observer.observe(document.body, { childList: true, subtree: true });
    timer = setTimeout(painted, 5000);
    check();
  }
  window.__T3_MOBILE_BRIDGE__ = Object.freeze({
    toggleSidebar,
    openRoute(path) {
      const dest = new URL(path, location.href);
      if (dest.origin !== location.origin) return false;
      location.assign(dest.href);
      return true;
    },
    insertDraft,
    setKeyboard,
    async reconnect() {
      const res = await fetch("/mobile/v1/sync", { cache: "no-store" });
      if (!res.ok) return false;
      if (currentSocket?.readyState !== ws.OPEN) location.reload();
      return true;
    },
    voiceEvent(payload) {
      window.dispatchEvent(
        new CustomEvent("t3mobile:voice", { detail: payload }),
      );
    },
  });
  function ready() {
    new MutationObserver(theme).observe(root, {
      attributes: true,
      attributeFilter: ["class", "style", "data-theme"],
    });
    new MutationObserver(() => { route(); theme(); }).observe(document.head, {
      subtree: true,
      childList: true,
      characterData: true,
    });
    post("ready");
    route();
    theme();
    watchDrawer();
    installDrawerGestures();
    overlayViewport();
    nativeVoice();
    watchFirstPaint();
  }
  document.readyState === "loading"
    ? addEventListener("DOMContentLoaded", ready, { once: true })
    : ready();
})();
