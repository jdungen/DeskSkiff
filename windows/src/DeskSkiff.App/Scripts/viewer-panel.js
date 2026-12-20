const controls = 'button,[role=button]';
const fields = 'textarea,input[type=text],[role=textbox][contenteditable=true]';
const disabled = e => e.closest(':disabled,[aria-disabled=true],[inert],[aria-busy=true]');
const label = e => (e.getAttribute('aria-label') ||
    document.getElementById(e.getAttribute('aria-labelledby'))?.innerText || e.title ||
    e.getAttribute('data-tooltip') || e.innerText || '').trim().replace(/\s+/g,' ');
const buttons = root => [...root.querySelectorAll(controls)].filter(visible);
const toggles = buttons(document).filter(e => /^Clipboard$/i.test(label(e)) && !disabled(e));
if (toggles.length > 1) return 'unsupported';
const toggle = toggles[0];
const expanded = () => toggle?.getAttribute('aria-expanded') === 'true' ||
    toggle?.getAttribute('aria-pressed') === 'true';
const visibleFields = () => [...document.querySelectorAll(fields)].filter(visible);
const read = field => field.isContentEditable ? field.innerText : field.value;
const action = e => /^(Paste( (as text|text|to (remote|computer|remote desktop)))?|Send( text| to remote)?|Type text)$/i.test(label(e));
function target() {
    const inputs = visibleFields();
    if (inputs.length !== 1) return null;
    const field = inputs[0];
    if (field.readOnly || disabled(field) || field.closest('[role=search]')) return null;
    for (let root = field.parentElement; root && root !== document.body; root = root.parentElement) {
        if (toggle && root.contains(toggle)) break;
        const matches = buttons(root).filter(action);
        if (matches.length > 1) return null;
        if (matches.length === 1) {
            const named = /clipboard|paste/i.test(
                [root.getAttribute('aria-label'),field.getAttribute('aria-label'),field.placeholder,
                 root.querySelector('h1,h2,h3,[role=heading]')?.innerText].join(' '));
            // The live popover is a sibling of the viewer. The Clipboard
            // toggle can become hidden while the popover is mounted.
            const associated = root.id && toggle?.getAttribute('aria-controls') === root.id;
            const live = field.matches('textarea') &&
                [field.placeholder,field.getAttribute('aria-label')].some(s => /^Input your text here/i.test(s || '')) &&
                /^Paste$/i.test(label(matches[0])) && buttons(root).some(e => /^(Close|Detach|Attach)$/i.test(label(e)));
            if (live) {
                const close = buttons(root).filter(e => /^Close$/i.test(label(e)));
                return {field, button:matches[0], close:close.length === 1 ? close[0] : null};
            }
            if (associated || (expanded() && named) ||
                (named && /^Paste/i.test(label(matches[0]))) ||
                (expanded() && !field.closest('form') && /^(Paste|Type text|Send text)/i.test(label(matches[0]))))
                return {field, button: matches[0]};
        }
    }
    return null;
}
if (operation === 'probe') {
    if (target()) return 'ready';
    if (!toggle || visibleFields().length || document.querySelector('dialog[open],[role=alertdialog]'))
        return 'unsupported';
    return 'ready';
}
if (operation === 'prepare') {
    if (editing) return 'editing';
    let pair = target(), opened = false;
    if (!pair && toggle && !expanded() && !visibleFields().length) {
        opened = true;
        toggle.click();
        for (let n = 0; n < 24 && !pair; n++) {
            await new Promise(resolve => setTimeout(resolve, 35));
            if (location.href !== address || !playing()) return 'changed';
            pair = target();
        }
    }
    if (!pair) return 'panelMissing';
    if (read(pair.field)) return 'occupied';
    window.__deskSkiffPaste = {...pair, opened};
    return 'prepared';
}
if (operation !== 'fill' && operation !== 'send') return 'unsupported';
const previous = window.__deskSkiffPaste;
delete window.__deskSkiffPaste;
const pair = target();
if (!pair || pair.field !== previous?.field ||
    (editing && active !== pair.field)) return 'changed';
const {field,button} = pair;
const value = contents.replace(/\r\n?/g, '\n');
if (operation === 'send') {
    if (read(field) !== value || !visible(button) || disabled(button) || !action(button))
        return 'review';
    button.click();
    // The real viewer keeps the panel open, shrinking the remote desktop.
    // Only close our own panel once the site clears it. Never close a
    // pre-existing editor or discard a draft, even during a second paste.
    if (previous.opened && pair.close && pair.close === previous.close) {
        for (let n = 0; n < 12; n++) {
            await new Promise(resolve => setTimeout(resolve, 30));
            if (location.href !== address || !playing()) break;
            const after = target();
            if (after?.field !== field || after.close !== pair.close) break;
            if (!read(field) && disabled(after.button) && !disabled(after.close)) {
                after.close.click();
                break;
            }
            if (read(field) !== value) break;
        }
    }
    return 'sent';
}
if (read(field)) return 'occupied';
if (button !== previous.button) return 'changed';
if ((field.maxLength >= 0 && value.length > field.maxLength) ||
    (field.tagName === 'INPUT' && value.includes('\n'))) return 'tooLarge';
if (field.isContentEditable) field.innerText = value;
else field.value = value;
field.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertFromPaste',data:value}));
// Give the site time to update the disabled Paste button after input.
for (let i = 0; i < 20; ++i) {
    await new Promise(resolve => setTimeout(resolve, 20));
    if (location.href !== address || !playing() || read(field) !== value) return 'review';
    const updated = target();
    if (updated?.field === field && !disabled(updated.button)) {
        window.__deskSkiffPaste = {...updated, opened:previous.opened};
        return 'filled';
    }
}
return 'review';
