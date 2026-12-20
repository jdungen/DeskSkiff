import WebKit

struct Desktop: Decodable, Identifiable, Hashable {
    let name: String
    let site: String
    let hasAnchor: Bool
    let linkID: String?
    var inUse = false
    var offline = false
    var id: [String] { [site, name] }
}

enum Access {
    static let home = URL(string: "https://unifi.ui.com/")!
    static let clients = URL(string: "https://unifi.ui.com/clients")!
    private static let hosts = ["unifi.ui.com", "account.ui.com", "sso.ui.com", "auth.ui.com"]

    // Accept only an exact Site Manager viewer destination read from the selected card.
    static func viewerURL(_ href: String) -> URL? {
        guard let url = URL(string: href, encodingInvalidCharacters: false),
              permits(url, sample: false), url.host() == home.host(),
              url.query() == nil, url.fragment() == nil else { return nil }
        let components = url.path().split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 6, components.prefix(3).elementsEqual(["", "clients", "remote"]),
              components.suffix(3).allSatisfy({ component in
                  guard let id = String(component).removingPercentEncoding else { return false }
                  return !id.isEmpty && id != "." && id != ".." && !id.contains("/") && !id.contains("\\")
              })
        else { return nil }
        return url
    }

    // Site Manager changes the route in place as the remote stream starts.
    // Only the original launch path and that same path plus /stream are valid.
    static func viewerBase(_ url: URL) -> URL? {
        if let base = viewerURL(url.absoluteString) { return base }
        let suffix = "/stream"
        guard url.absoluteString.hasSuffix(suffix) else { return nil }
        return viewerURL(String(url.absoluteString.dropLast(suffix.count)))
    }

    static func matchesViewer(_ url: URL, launch: URL) -> Bool {
        guard viewerURL(launch.absoluteString) != nil, let base = viewerBase(url) else { return false }
        // The site may escape colons in an identifier when changing routes.
        // viewerURL rejects embedded separators before this comparison.
        return base.path(percentEncoded: false).utf8.elementsEqual(launch.path(percentEncoded: false).utf8)
    }

    static func permits(_ url: URL?, sample: Bool) -> Bool {
        guard let url else { return false }
        if url.absoluteString == "about:blank" { return true }
        guard !sample, url.scheme == "https", let host = url.host(),
              url.user() == nil, url.password() == nil,
              url.port == nil || url.port == 443 else { return false }
        return hosts.contains(host)
    }
}

struct Listing: Decodable, Equatable {
    let phase: String
    let cards: [Desktop]
    let didVisit: Bool
    let didEnable: Bool
    let userTookOver: Bool
}

enum Directory {
    enum Activation: Equatable {
        case viewer(URL)
        case clicked
        case unavailable
    }

    // Runs in WebKit's isolated client world. No injected handlers on sign-in origins or child viewers.
    static let channel = "deskSkiffDirectory"
    private static let script = #"""
    if (window !== window.top || (sample ? location.href !== 'about:blank'
          : location.origin !== 'https://unifi.ui.com')) return null;
    const visible = e => e.getClientRects().length && getComputedStyle(e).visibility === 'visible' &&
                           !e.closest('[hidden],[aria-hidden=true]');
    const text = e => e.textContent.replace(/\s+/g,' ').trim();
    const excluded = 'table,[role=table],[role=row],form,dialog,[role=dialog],[contenteditable=true]';
    const ownLabel = e => [e.getAttribute('aria-label'),e.getAttribute('title'),e.getAttribute('data-tooltip'),
                           text(e).replace(/\s*NEW$/i,'').trim()].filter(Boolean);
    const signedOut = () => document.querySelector('input[type=password],input[autocomplete=one-time-code]');
    const modalOpen = () => [...document.querySelectorAll('dialog[open],[role=dialog]')].some(visible);
    const clientsPath = path => /^\/(?:site-manager\/)?clients\/?$/i.test(path);

    function clientsControl() {
      const candidates = new Set();
      for (const el of document.querySelectorAll('a[href],[aria-label],[title],[data-tooltip],nav button,[role=navigation] button,[role=tab],aside button,nav [role=button],aside [role=button]')) {
        if (el.closest(excluded) || !visible(el)) continue;
        const nav = el.closest('nav,aside,[role=navigation],[role=tablist]');
        const target = el.closest('a[href],button,[role=button],[role=tab],[role=link]');
        if (!target || target.matches(':disabled,[aria-disabled=true],[aria-selected=true],[aria-current=page]')) continue;
        if (target.matches('a[href]')) {
          const u = URL.parse(target.getAttribute('href'), location.href);
          if (!u || u.protocol !== 'https:' || u.origin !== location.origin ||
              u.username || u.password || target.hasAttribute('download') ||
              (target.target && target.target !== '_self') || u.href === location.href) continue;
          const hashRoute = u.pathname === '/' && clientsPath(u.hash.slice(1));
          if (!clientsPath(u.pathname) && !hashRoute) continue;
        } else if (!nav || !ownLabel(el).some(v => /^clients$/i.test(v))) continue;
        candidates.add(target);
      }
      return candidates.size === 1 ? [...candidates][0] : null;
    }

    function desktopLabels() {
      return [...document.querySelectorAll('label,span,div,p,h1,h2,h3,h4,strong,b,[role=switch]')]
        .filter(e => !e.closest('table,[role=row],dialog,[role=dialog]') && e.childElementCount <= 4 &&
          (e.getAttribute('aria-label') === 'Remote Desktops' ||
           [...e.childNodes].some(n => n.nodeType === Node.TEXT_NODE && n.textContent.trim() === 'Remote Desktops')) &&
          visible(e));
    }
    function desktopSwitch(labels) {
      const candidate = new Set();
      const selector = 'input[type=checkbox],[role=switch],[role=checkbox]';
      for (const label of labels) {
        const associated = label.closest('label')?.control;
        if (associated?.matches(selector)) { candidate.add(associated); continue; }
        for (let node = label, depth = 0; node && depth <= 3; node = node.parentElement, depth++) {
          if (node.matches(selector)) { candidate.add(node); break; }
          if (text(node) !== 'Remote Desktops' || node.matches('form,main,body')) break;
          const found = node.querySelectorAll(selector);
          if (found.length === 1) { candidate.add(found[0]); break; }
        }
      }
      return candidate.size === 1 ? [...candidate][0] : null;
    }
    function checked(control) {
      if (!control) return null;
      if (control.matches('input[type=checkbox]')) return control.indeterminate ? null : control.checked;
      if (control.getAttribute('aria-checked') === 'false') return false;
      return control.getAttribute('aria-checked') === 'true' ? true : null;
    }

    function cardLinks(card) {
      const links = [...card.querySelectorAll('a[href]')];
      const enclosing = card.closest('a[href]');
      if (enclosing) links.push(enclosing);
      return links;
    }

    function collect() {
      const cards = [];
      for (const e of document.querySelectorAll('a,button,[role=button],article,li,div,[role=listitem]')) {
        if (e.closest(excluded + ',nav,aside,[role=navigation]') || cards.some(c => c.e.contains(e))) continue;
        const box = e.getBoundingClientRect();
        if (box.width < 110 || box.width > 610 || box.height < 90 || box.height > 480 || !visible(e)) continue;
        if (e.querySelector('input,textarea,select,iframe,table,[role=row]')) continue;
        const target = 'a[href],button,[role=button]';
        if (!e.matches(target) && !e.querySelector(target) && getComputedStyle(e).cursor !== 'pointer' &&
            ![...e.children].some(child => getComputedStyle(child).cursor === 'pointer')) continue;
        let lines = e.innerText.split(/\n+/).map(x => x.trim()).filter(Boolean);
        if (lines.length === 1) {
          const labels = [...e.querySelectorAll('span,p,small,strong,b,div')].filter(n =>
            n.childElementCount === 0 && visible(n) && text(n));
          lines = labels.map(text);
        }
        // A session in progress has an "Open <computer>" button in place
        // of the viewer link. Its separate caption still names the machine and site.
        const links = cardLinks(e);
        const buttons = [...e.querySelectorAll('button,[role=button]')];
        const openNames = links.length ? [] : buttons.flatMap(b =>
          ownLabel(b).map(value => value.match(/^Open (.+)$/i)?.[1]).filter(Boolean));
        if (openNames.length) {
          const captions = buttons.map(b => b.innerText.split(/\n+/).map(x => x.trim()).filter(Boolean))
            .filter(pair => pair.length === 2 && openNames.includes(pair[0]));
          if (captions.length === 1) lines = captions[0];
          else lines = lines.filter(s => !openNames.some(name => s === 'Open ' + name) &&
                                          !/^(In use|In session|Busy|Open)$/i.test(s));
        }
        const offline = lines.some(s => /^offline$/i.test(s));
        if (lines.length === 3) lines = lines.filter(s => !/^(Online|Offline|Connect|Remote Desktop)$/i.test(s));
        if (lines.length !== 2 || lines.some(x => x.length > 96 || x === 'Remote Desktops')) continue;
        cards.push({e, name:lines[0], site:lines[1], links, offline, inUse:openNames.includes(lines[0])});
      }
      return cards.filter(c => cards.filter(d => d.site === c.site && d.name === c.name).length === 1);
    }

    let didVisit = visited, didEnable = enabled, userTookOver = manual;
    function read(auto) {
      function snapshot(phase, items = []) {
        // Keep only the current page's links in the isolated world. Native rows
        // get opaque identities, so a relabeled or replaced link invalidates old selections.
        const current = new Map();
        const cards = items.map(({name,site,links,inUse,offline}) => {
          let linkID = null;
          if (!sample && links.length === 1) {
            const href = links[0].href;
            linkID = window.__deskSkiffLinkIDs?.get(href) ?? crypto.randomUUID();
            current.set(href,linkID);
          }
          return {name,site,hasAnchor:links.length > 0,linkID,inUse,offline};
        });
        window.__deskSkiffLinkIDs = current;
        return {phase, didVisit, didEnable, userTookOver, cards};
      }
      if (signedOut()) return snapshot('private');
      const labels = desktopLabels();
      const canNavigate = auto && !userTookOver && !modalOpen() && !document.fullscreenElement;
      if (!labels.length) {
        // Sign-in can land on Sites, whose dashboard includes promotional video.
        if (canNavigate && !didVisit && (sample || location.pathname === '/' ||
            location.pathname === '/site-manager' || location.pathname === '/site-manager/')) {
          const link = clientsControl();
          if (link) {
            didVisit = true;
            link.click();
            schedule();
            return snapshot('opening');
          }
        }
        return snapshot('waiting');
      }
      didVisit = true;
      const control = desktopSwitch(labels);
      if (checked(control) === false) {
        if (canNavigate && !didEnable && !control.matches(':disabled,[aria-disabled=true]') &&
            !(control.form && control.type === 'submit')) {
          didEnable = true;
          control.click();
          schedule();
          return snapshot('enabling');
        }
        return snapshot('off');
      }
      const items = collect();
      if (items.length || checked(control) === true) didEnable = true;
      return snapshot('clients', items);
    }
    if (operation === 'connect') {
      const labels = desktopLabels();
      if (signedOut() || !labels.length || checked(desktopSwitch(labels)) === false || modalOpen()) return false;
      const items = collect();
      const match = items.find(c => c.site === site && c.name === name);
      const card = match?.e;
      const disabled = '[inert],:disabled,[aria-disabled=true],[aria-busy=true]';
      if (!card || match.inUse || card.closest(disabled) || card.querySelector(disabled) ||
          card.innerText.split(/\n/).some(line => /^offline$/i.test(line.trim()))) return false;
      // A live card has both a session link and a preview button. Read the link
      // from this card only, without triggering either of the site's click handlers.
      const links = match.links;
      if (!sample && expectedLink && !links.length) return false;
      if (!sample && links.length) {
        if (links.length !== 1 || !clientsPath(location.pathname)) return false;
        const link = links[0];
        if (!expectedID || window.__deskSkiffLinkIDs?.get(link.href) !== expectedID ||
            items.some(other => other !== match && other.links.some(a => a.href === link.href))) return false;
        if (link.closest('[download],[aria-haspopup],[role=menuitem],form,[inert],[aria-disabled=true],[hidden]')) return false;
        const label = (link.getAttribute('aria-label') || link.title || '').trim();
        if (/^Open remote session on /i.test(label) && label.slice('Open remote session on '.length) !== name) return false;
        const url = URL.parse(link.getAttribute('href'),location.href);
        if (!url || url.origin !== location.origin || url.username || url.password ||
            !url.pathname.startsWith('/clients/remote/')) return false;
        return url.href;
      }
      const interactive = 'a[href],button,[role=button]';
      const actions = [...card.querySelectorAll(interactive)].filter(visible);
      if (actions.length > 1) return false;
      card.scrollIntoView({block:'center',inline:'center',behavior:'instant'});
      const box = card.getBoundingClientRect();
      const point = document.elementFromPoint(box.x+box.width/2,box.y+box.height*0.38);
      if (!point || !card.contains(point) || point.closest(disabled)) return false;
      // A preview may be the only clickable area. Avoid secondary actions such as menus.
      const target = card.matches(interactive) ? card : actions[0] ?? point;
      if (target.closest('[aria-haspopup],[role=menuitem],[download],form')) return false;
      const label = target.getAttribute('aria-label') || target.getAttribute('title') || '';
      if (/delete|remove|forget|settings|edit|disable|unpair|options/i.test(label)) return false;
      const anchor = target.closest('a[href]');
      if (anchor) {
        const url = URL.parse(anchor.getAttribute('href'),location.href);
        if (!url || url.origin !== location.origin || url.protocol !== 'https:' ||
            url.username || url.password) return false;
      }
      const clickable = target instanceof HTMLElement ? target : target.closest('button,div,a');
      if (!clickable || !card.contains(clickable)) return false;
      clickable.click();
      return true;
    }
    if (operation === 'reveal') {
      if (signedOut() || !desktopLabels().length) return false;
      const match = collect().find(c => c.site === site && c.name === name);
      if (!match) return false;
      match.e.scrollIntoView({block:'center',inline:'center'});
      match.e.animate([{outline:'3px solid #087ff5',outlineOffset:'3px'},
                       {outline:'3px solid #087ff5',outlineOffset:'3px'},
                       {outline:'3px solid transparent',outlineOffset:'3px'}],{duration:2300});
      return true;
    }
    if (operation === 'scan') return JSON.stringify(read(false));
    window.__deskSkiffStop?.();
    let timer = null, previous = '';
    function update() {
      timer = null;
      const result = JSON.stringify(read(true));
      if (result !== previous) {
        previous = result;
        window.webkit.messageHandlers.deskSkiffDirectory.postMessage({ticket, result});
      }
    }
    // Coalesce bursts without starving a constantly changing client list.
    function schedule() { if (!timer) timer = setTimeout(update, 325); }
    function takeOver(event) {
      if (event.isTrusted && !signedOut() && !event.target.closest?.('input[type=email],form')) {
        userTookOver = true;
        schedule();
      }
    }
    const observer = new MutationObserver(schedule);
    observer.observe(document.documentElement, {subtree:true,childList:true,characterData:true,attributes:true,
        attributeFilter:['aria-checked','checked','aria-hidden','aria-label','title','hidden','class','href']});
    const refreshEvents = ['popstate','pageshow','change','resize','hashchange','visibilitychange'];
    for (const type of refreshEvents) window.addEventListener(type,schedule,true);
    for (const type of ['pointerdown','keydown']) window.addEventListener(type,takeOver,true);
    window.__deskSkiffStop = () => {
      delete window.__deskSkiffStop;
      clearTimeout(timer);
      observer.disconnect();
      for (const type of refreshEvents) window.removeEventListener(type,schedule,true);
      for (const type of ['pointerdown','keydown']) window.removeEventListener(type,takeOver,true);
    };
    update();
    return true;
    """#

    @MainActor private static func run(_ web: WKWebView, sample: Bool, operation: String,
                                      item: Desktop? = nil, ticket: Int = 0, visited: Bool = false,
                                      enabled: Bool = false, manual: Bool = false) async throws -> Any? {
        try await web.callAsyncJavaScript(script, arguments: [
            "sample": sample, "operation": operation, "ticket": ticket, "visited": visited,
            "enabled": enabled, "manual": manual, "name": item?.name ?? "", "site": item?.site ?? "",
            "expectedLink": item?.hasAnchor ?? false, "expectedID": item?.linkID ?? ""
        ], contentWorld: .defaultClient)
    }

    @MainActor static func watch(_ web: WKWebView, sample: Bool, ticket: Int, visited: Bool,
                                 enabled: Bool, manual: Bool) async throws {
        _ = try await run(web, sample: sample, operation: "watch", ticket: ticket,
                          visited: visited, enabled: enabled, manual: manual)
    }

    @MainActor static func scan(_ web: WKWebView, sample: Bool) async throws -> [Desktop]? {
        guard let raw = try await run(web, sample: sample, operation: "scan") as? String else { return nil }
        return try JSONDecoder().decode(Listing.self, from: Data(raw.utf8)).cards
    }

    @MainActor static func activate(_ item: Desktop, in web: WKWebView, sample: Bool) async throws -> Activation {
        let result = try await run(web, sample: sample, operation: "connect", item: item)
        if let href = result as? String, !sample, let url = Access.viewerURL(href) { return .viewer(url) }
        return (result as? Bool) == true ? .clicked : .unavailable
    }

    @MainActor static func reveal(_ item: Desktop, in web: WKWebView, sample: Bool) async throws -> Bool {
        try await run(web, sample: sample, operation: "reveal", item: item) as? Bool ?? false
    }
}

#if DEBUG
enum Sample {
    static let page = """
    <!doctype html><html lang="en"><meta charset="utf-8"><title>Sample desktops</title>
    <style>
    :root {color-scheme:light dark;font:14px -apple-system;color:CanvasText;background:Canvas}
    body {max-width:960px;margin:7vh auto;padding:0 5%}
    h1 {font-size:26px;letter-spacing:-.6px;margin-bottom:6px}
    p {opacity:.7;line-height:1.55;max-width:600px}
    section {display:grid;grid-template-columns:repeat(3,1fr);gap:18px;margin:32px 0}
    button {font:inherit;color:inherit;cursor:pointer;text-align:left;border:0;background:none;border-radius:12px;padding:0 0 8px}
    button:before {content:"";display:block;background:linear-gradient(135deg,#142d53,#318cf0 55%,#76e5cd);aspect-ratio:16/10;border-radius:12px}
    button:nth-child(2):before {background:linear-gradient(135deg,#442544,#bb5640 55%,#ffce88)}
    button:nth-child(3):before {background:linear-gradient(135deg,#20244e,#675add 55%,#b7ccff)}
    b,small {display:block;margin:10px 0 0 3px} small {margin-top:3px;opacity:.65}
    table {text-align:left;width:100%;margin-top:30px;border-spacing:0}
    td,th {padding:11px;border-bottom:1px solid #8884}
    </style>
    <h1>Remote Desktops</h1>
    <p>Offline sample. Double-click a name in the sidebar or click its card to open a sample window. No remote computer is involved.</p>
    <section>
    <button><b>Aurora</b><small>Demo Studio</small></button>
    <button><b>Ember</b><small>Demo Studio</small></button>
    <button><b>Quartz</b><small>Demo Studio</small></button>
    </section>
    <table><tr><th>Other clients</th><th>Site</th></tr>
    <tr><td>Printer</td><td>West Office</td></tr><tr><td>Phone</td><td>Field Office</td></tr></table>
    <script>
    for(const card of document.querySelectorAll("button")) card.onclick=()=>{
        const child=window.open('about:blank','_blank');
        if(!child) return;
        child.document.body.style.cssText="font:18px -apple-system;text-align:center;padding:15vh 6vw;background:#102039;color:white";
        const h=child.document.createElement('h1');
        h.textContent=card.querySelector('b').textContent;
        child.document.body.append(h, 'Sample window only. No connection was made.');
        child.document.title=h.textContent;
    }
    </script></html>
    """
}
#endif
