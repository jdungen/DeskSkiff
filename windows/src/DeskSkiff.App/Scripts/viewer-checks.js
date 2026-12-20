if (window !== window.top || location.origin !== 'https://unifi.ui.com' ||
    location.href !== address) return 'changed';
const visible = e => e && e.getBoundingClientRect().width > 0 &&
    e.getBoundingClientRect().height > 0 && getComputedStyle(e).visibility === 'visible' &&
    !e.closest('[hidden],[aria-hidden=true],[inert]');
function mediaState() {
    const videos = [...document.querySelectorAll('video')];
    if (!videos.length) return 'noVideo';
    let state = 'notPlaying';
    for (const e of videos) {
        if (e.paused || e.ended || e.readyState < 2 || e.currentTime <= 0 || !e.videoWidth) continue;
        if (e.getBoundingClientRect().width < 100) { state = 'offscreen'; continue; }
        if (operation === 'inline' && !e.srcObject) continue;
        if (e.srcObject?.active === false) { state = 'inactive'; continue; }
        return 'playing';
    }
    return state;
}
const playing = () => mediaState() === 'playing';
if (operation === 'inline') return playing();
if (operation === 'status') return mediaState();
const active = document.activeElement;
const editing = visible(active) && (active?.isContentEditable ||
    active?.matches('input,textarea,select,[role=textbox],iframe'));
if (operation === 'probe' && editing) return 'editing';
if (!playing() || document.querySelector('input[type=password],input[autocomplete=one-time-code]'))
    return 'notPlaying';
