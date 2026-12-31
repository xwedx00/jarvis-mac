/// Runs in the page before its own code: Space pressed twice within 350 ms opens the microphone, unless somebody is writing. The
/// first press already wakes the microphone, so that it is there at the second one.
enum DoubleSpace {
    static let script = #"""
    (() => {
      const app = m => window.webkit.messageHandlers.jarvis.postMessage(m);
      const active = () => { let e = document.activeElement; while (e?.shadowRoot?.activeElement) e = e.shadowRoot.activeElement; return e; };
      const noText = /^(button|checkbox|radio|range|color|file|submit|reset|image)$/;
      const isField = e => !!e && (e.isContentEditable || e.tagName === 'TEXTAREA' || (e.tagName === 'INPUT' && !noText.test(e.type)));
      // Space presses a button or opens a list when it has the focus.
      const isControl = e => !!e && !isField(e) && (/^(BUTTON|SELECT|INPUT|SUMMARY)$/.test(e.tagName) || e.getAttribute?.('role') === 'button');
      const read = e => e.isContentEditable ? e.textContent : e.value;
      const empty = e => {
        if (!read(e)) return;
        if (e.isContentEditable) e.textContent = ''; else e.value = '';
        e.dispatchEvent(new Event('input', {bubbles: true}));
      };
      const mine = e => { e.preventDefault(); e.stopImmediatePropagation(); };
      let first = null, isDown = false;
      addEventListener('keydown', e => {
        if (e.code !== 'Space' || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || e.isComposing) { first = null; return; }
        if (e.repeat) { if (isDown) mine(e); else first = null; return; }
        const at = active(), field = isField(at) ? at : null;
        if (first && first.at === at && e.timeStamp - first.time <= 350) {
          first = null; isDown = true; mine(e);
          app({do: 'microphone'});
          if (field) {
            empty(field);
            // In case the system has put its full stop there after all.
            setTimeout(() => { if (/^[\s.]*$/.test(read(field))) empty(field); }, 30);
          }
          return;
        }
        first = isControl(at) || (field && read(field).trim()) ? null : {at, time: e.timeStamp};
        if (first) app({do: 'wake'});
      }, true);
      addEventListener('keyup', e => { if (e.code === 'Space' && isDown) { isDown = false; mine(e); } }, true);
    })();
    """#
}
