import Foundation

enum BrowserDesignScript {
    static let handlerName = "hekaDesign"
    static let stop = "if (window.__hekaDesign) { window.__hekaDesign.stop(); }"

    static var start: String {
        let styles = DesignSelection.curatedStyles.map { "'\($0)'" }.joined(separator: ",")
        return """
        (() => {
          if (window.__hekaDesign) { return; }
          const curated = [\(styles)];
          const post = (value) => window.webkit.messageHandlers.\(handlerName).postMessage(JSON.stringify(value));
          const box = document.createElement('div');
          box.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;box-sizing:border-box;display:none;top:0;left:0;border:2px solid #0a84ff;background:rgba(10,132,255,0.15)';
          const escape = (value) => (window.CSS && CSS.escape) ? CSS.escape(value) : String(value).replace(/[^a-zA-Z0-9_-]/g, '\\\\$&');
          const unique = (selector) => { try { return document.querySelectorAll(selector).length === 1; } catch (error) { return false; } };
          const part = (element) => {
            const tag = element.tagName.toLowerCase();
            if (element.id) { return '#' + escape(element.id); }
            const testID = element.getAttribute('data-testid');
            if (testID) { return tag + '[data-testid="' + testID.replace(/["\\\\]/g, '') + '"]'; }
            const classes = Array.from(element.classList).filter((name) => /^[A-Za-z_-][\\w-]*$/.test(name) && name.length < 40).slice(0, 2);
            let text = tag + classes.map((name) => '.' + escape(name)).join('');
            const parent = element.parentElement;
            if (parent) {
              const same = Array.from(parent.children).filter((sibling) => sibling.tagName === element.tagName);
              if (same.length > 1) { text += ':nth-of-type(' + (same.indexOf(element) + 1) + ')'; }
            }
            return text;
          };
          const selectorFor = (element) => {
            const parts = [];
            for (let node = element; node && node.nodeType === 1 && node !== document.documentElement; node = node.parentElement) {
              parts.unshift(part(node));
              const selector = parts.join(' > ');
              if (node.id || unique(selector) || parts.length >= 8) { return selector; }
            }
            return parts.join(' > ') || 'html';
          };
          const block = (event) => { event.preventDefault(); event.stopPropagation(); event.stopImmediatePropagation(); };
          const over = (event) => {
            if (!(event.target instanceof Element)) { return; }
            const rect = event.target.getBoundingClientRect();
            Object.assign(box.style, { display: 'block', left: rect.left + 'px', top: rect.top + 'px', width: rect.width + 'px', height: rect.height + 'px' });
          };
          const click = (event) => {
            block(event);
            const element = event.target;
            if (!(element instanceof Element)) { return; }
            const computed = getComputedStyle(element);
            const styles = {};
            for (const name of curated) { styles[name] = computed.getPropertyValue(name); }
            const html = element.outerHTML.slice(0, \(DesignSelection.maximumHTMLCharacters + 1)).replace(/[\\ud800-\\udbff]$/, '');
            post({ kind: 'select', tag: element.tagName, selector: selectorFor(element), html: html, styles: styles });
          };
          const key = (event) => { if (event.key === 'Escape') { block(event); post({ kind: 'exit' }); } };
          const swallowed = ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'dblclick', 'auxclick', 'contextmenu', 'submit'];
          document.documentElement.appendChild(box);
          window.addEventListener('mouseover', over, true);
          window.addEventListener('click', click, true);
          window.addEventListener('keydown', key, true);
          swallowed.forEach((name) => window.addEventListener(name, block, true));
          window.__hekaDesign = { stop: () => {
            window.removeEventListener('mouseover', over, true);
            window.removeEventListener('click', click, true);
            window.removeEventListener('keydown', key, true);
            swallowed.forEach((name) => window.removeEventListener(name, block, true));
            box.remove();
            delete window.__hekaDesign;
          } };
        })();
        """
    }
}
