if (window !== window.top || (sample ? !/^(about:blank|data:)/.test(location.href)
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
    // Windows: a DevTools binding that exists only in DeskSkiff's isolated world.
        deskSkiffDirectory(JSON.stringify({ticket, result}));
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
