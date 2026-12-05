// Synthetic DOM shaped after the audited T3 sidebar, LegendList and composer anchors.
export function composerHtml(collapsed = false, stop = false) {
  const controls = '<button type="button" data-model aria-label="Model and reasoning effort"><span data-chat-provider-model-picker-label>GPT-6.2-Sol</span><span> · Extra High</span></button><div data-resting-block="mode"><button type="button" aria-label="Permissions"><svg width="14" height="14" viewBox="0 0 14 14"><path d="M2 7L6 11L12 2" stroke="currentColor" fill="none"/></svg><span data-composer-control-label>Full access</span></button></div>';
  const send = '<button type="' + (collapsed || stop ? 'button' : 'submit') + '" ' + (collapsed ? 'data-chat-composer-transition-actions="true" ' : '') + 'aria-label="' + (stop ? 'Stop generation' : 'Send') + '">' + (stop ? '■' : '↑') + '</button>';
  return '<input type="file" multiple hidden><div data-chat-composer-surface="true" data-chat-composer-mobile-collapsed="' + collapsed + '">' + (collapsed
    ? '<div class="prompt-row"><button type="button" data-chat-composer-transition-prompt="true" onclick="setComposer(false)">Ask anything...</button>' + (stop ? '<span data-chat-composer-transition-actions="true" data-chat-composer-collapsed-controls="true">' + send.replace('data-chat-composer-transition-actions="true" ', '') + '</span>' : send) + '</div><div class="resting-height"><div class="resting-position"><div data-chat-composer-resting-controls="true">' + controls + '</div></div></div><div data-chat-composer-body="true" hidden><div class="ProseMirror" contenteditable="true" role="textbox"></div></div>'
    : '<div data-chat-composer-body="true"><div class="ProseMirror" contenteditable="true" role="textbox"></div></div><div data-chat-composer-footer="true"><div class="me-2"><button type="button" data-attachment aria-label="Attach files">⊕</button></div><div data-chat-composer-actions="right" data-chat-composer-transition-actions="true"><div data-chat-composer-controls="footer">' + controls + '</div><button type="button" data-chat-composer-speech="true">Mic</button><span class="inline-flex">' + send + '</span></div></div>') + '</div>';
}
export const fixtureHtml = `<!doctype html><html data-t3m-native-nav><head>
<meta name="viewport" content="width=device-width, initial-scale=1, interactive-widget=resizes-content, viewport-fit=cover">
<title>Mobile shell regression fixture</title><script>
window.events=[]; window.__T3_NATIVE_VOICE__=1;
window.composerHtml=${composerHtml.toString()};window.setComposer=(collapsed,stop)=>document.querySelector('[data-chat-composer-form]').innerHTML=composerHtml(collapsed,stop);
window.webkit={messageHandlers:{t3Mobile:{postMessage:m=>events.push(m)}}};
</script><style>
*{box-sizing:border-box}
:root{--background:#fff;--foreground:#222;--border:#ddd;--sidebar-border:#ccc;--primary:#3468f5;--radius:8px;--card:#fff;--muted:#eee;--message-action:#222;--message-action-foreground:#fff}
html.dark{--background:#191919;--foreground:#eee;--border:#444;--sidebar-border:#444;--card:#222;--muted:#333;--surface-raised:#292929}
body{font:14px system-ui;color:var(--foreground);background:var(--background)}
button{color:inherit} #root{position:relative} [data-chat-header]{display:flex;align-items:center;gap:8px;height:44px}
[data-sidebar-control]{display:flex} [data-sidebar-control] button{width:32px;height:32px}
.drawer{display:none;position:fixed;inset:0 auto 0 0;z-index:20;max-height:90vh;background:var(--background);transition:opacity 200ms,translate 200ms}
.drawer[data-open]{display:block}.drawer>.pt-safe{height:100%;display:flex;flex-direction:column;padding:40px 0 35px 20px;box-sizing:border-box}
[data-sidebar-topbar]{height:60px}[data-slot="sidebar-header"]{padding:8px}
[data-slot="sidebar-content"]{flex:1;min-height:0;overflow:auto;padding:0 8px}
[data-slot="sidebar-footer"]{padding:8px} [data-sidebar-row]{display:block;padding:4px;width:100%;text-align:left;background:transparent;border:0;color:inherit}
.messages-timeline-scroll{height:700px;overflow:auto}.messages-timeline-scroll>:first-child{box-sizing:content-box;height:1500px}
[data-floating-subagents]{position:absolute;bottom:115px;right:8px;height:28px}
[data-chat-composer-overlay]{position:absolute;inset:auto 0 0;pointer-events:none}
[data-chat-composer-overlay].inset-0{inset:0;display:flex;align-items:center}
[data-chat-composer-stack]{pointer-events:auto;width:100%;background:var(--background)}
[data-chat-composer-form]{margin:0;padding:0 8px}
[data-chat-composer-surface]{border-radius:16px}
[data-chat-composer-body]{padding:14px 16px 8px}
[contenteditable]{min-height:26px;line-height:26px;outline:none}
[data-chat-composer-footer]{display:flex;padding:0 8px 8px;align-items:center}
.me-2{margin-inline-end:8px}
[data-chat-composer-actions], [data-chat-composer-controls], [data-chat-composer-resting-controls]{display:flex;align-items:center;justify-content:flex-end;gap:8px;min-width:0;flex:1}
[data-chat-composer-controls]>button{min-width:52px;flex-shrink:0}
[data-chat-composer-controls] button, [data-chat-composer-resting-controls] button{height:28px;padding:0 8px;display:inline-flex;align-items:center;gap:4px;border:0;background:transparent}
[data-chat-provider-model-picker-label]{overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
[data-resting-block]{display:flex;flex-shrink:0}
[data-chat-composer-actions] button[type=submit], button[data-chat-composer-transition-actions], [data-chat-composer-collapsed-controls] button{width:32px;height:32px;padding:0;border:0;border-radius:50%;background:var(--message-action);color:var(--message-action-foreground)}
.inline-flex{display:inline-flex}
.prompt-row{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px 12px}
[data-chat-composer-transition-prompt]{min-width:0;flex:1;border:0;background:transparent}
.resting-height{height:32px}.resting-position{position:absolute;bottom:8px;left:16px;right:16px;min-width:0}
[data-chat-composer-resting-controls]{position:relative;width:max-content;max-width:100%;gap:4px}
[hidden]{display:none!important}
[data-scroll-to-end]{position:absolute;bottom:138px;right:14px}
</style></head><body><div id="root"><div data-slot="sidebar-wrapper"><div data-chat-header>
<div data-sidebar-control><button data-sidebar="trigger" onclick="window.toggleCount=(window.toggleCount||0)+1;document.querySelector('.drawer').toggleAttribute('data-open')">☰</button></div><span data-title>Fixture thread</span></div>
<div class="messages-timeline-scroll"><div class="legend-list-content-container"><p>First message</p><p style="padding-top:1400px">Last message</p></div></div>
<button data-scroll-to-end>↓</button><div data-floating-subagents="true">&#x1f465; 1/1</div><div data-chat-composer-overlay="true" class="inset-x-0"><div data-chat-composer-stack="true">
<form data-chat-composer-form="true" onsubmit="event.preventDefault()">${composerHtml()}</form>
</div></div></div></div>
<div class="drawer" data-slot="sidebar" data-sidebar="sidebar" data-mobile="true"><div class="pt-safe pb-safe pl-safe">
<div data-sidebar-topbar="true">Hidden topbar</div><div data-slot="sidebar-header"><input placeholder="Search threads" /></div><div data-slot="sidebar-content">
<div data-testid="sidebar-project-folder"><button data-sidebar-row="folder:one" data-case="folder"><span>Project folder</span></button></div>
<button data-sidebar-row="shelf:running" data-case="running" aria-expanded="false">Running 2 ⌄</button>
<button data-sidebar-row="shelf:settled" data-case="settled">Settled ⌄</button>
<button data-sidebar-row="settled:more" data-case="more">Show more</button>
<div role="button" data-sidebar-row="thread:expanded" data-case="expanded" aria-expanded="false">Expandable thread</div>
<div role="button" data-sidebar-row="thread:nested" data-case="nested"><span>Nested actions</span><button data-nested="button">Arrow</button><span role="button" data-nested="role">Arrow</span><a href="#fixture" data-nested="anchor">Link</a><span aria-expanded="false" data-nested="expanded">Expand</span><span aria-haspopup="menu" data-nested="popup">Menu</span><span role="menuitem" data-nested="menuitem">Item</span></div>
<div role="button" data-sidebar-row="thread:plain" data-case="plain"><span>Open thread</span></div>
<div role="button" data-sidebar-row="draft:terminal" data-sidebar-draft-kind="terminal">Hidden terminal</div>
</div><div data-slot="sidebar-footer"><button>Settings</button></div></div></div>
</body></html>`;
