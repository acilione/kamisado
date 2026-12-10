import { normalizePeerInvitation } from '../shared/peer-invitation.js';
import { normalizeGameInvitation } from '../shared/invitation-url.js';
import { createMeteredCredential } from '../shared/turn-provider.js';
import { createLocalHost } from './local-host.js';


window.__KAMISADO_MOBILE__ = true;
document.body.classList.add('mobile-app');
const game = document.getElementById('app')!;
const toolbar = document.createElement('nav');
toolbar.className = 'mobile-session';
toolbar.innerHTML = '<button id="mobile-home-button" type="button">Main menu</button><span>Kamisado</span>';
game.prepend(toolbar);
let local: ReturnType<typeof createLocalHost> | undefined;
let opening = false;


function mayLeave(): boolean {
    return document.getElementById('game-screen')!.classList.contains('hidden') ||
        confirm('Leave this game? Unfinished games are not saved.');
}

async function join(invitation?: string): Promise<void> {
    if (opening || !mayLeave()) return;
    const code = invitation ? normalizePeerInvitation(invitation) : '';
    opening = true;
    await local?.close();
    window.location.replace(location.pathname + '?peer=guest' + (code ? '#' + code : ''));
}
window.__KAMISADO_JOIN_PEER__ = invitation => { void join(invitation); };
window.__KAMISADO_OPEN_LAN__ = value => {
    const url = normalizeGameInvitation(value);
    if (window.webkit?.messageHandlers.device) window.webkit.messageHandlers.device.postMessage({ action: 'open', url });
    else window.location.assign(url);
};
document.getElementById('mobile-home-button')!.addEventListener('click', async () => {
    if (!mayLeave()) return;
    await local?.close();
    window.location.replace(location.pathname + '?setup=1');
});

function openLink(url: string): void {
    try { void join(normalizePeerInvitation(url)); }
    catch { document.getElementById('connection-notice')!.textContent = 'This is not a valid Kamisado invitation.'; }
}

async function boot(): Promise<void> {
    const provider = window.webkit?.messageHandlers.turnProvider;
    if (provider) window.__KAMISADO_CREATE_TURN__ = request => createMeteredCredential(request, http => provider.postMessage(http));
    if (window.webkit?.messageHandlers.device) {
        window.__KAMISADO_SHARE__ = async link => {
            window.webkit!.messageHandlers.device!.postMessage({ action: 'share', url: link });
            return 'shared';
        };
        window.addEventListener('kamisado-invitation', event => openLink((event as CustomEvent<string>).detail));
    }
    if (opening) return;
    const guest = new URLSearchParams(location.search).get('peer') === 'guest';
    if (!guest) {
        history.replaceState({}, '', location.pathname + '?peer=host');
        local = createLocalHost();
        window.__KAMISADO_SOCKET_FACTORY__ = () => local!.connect();
    }
    await import('../client/client.js');
}

document.addEventListener('visibilitychange', () => local?.setSuspended(document.hidden));
window.addEventListener('pagehide', () => { void local?.close(); });
void boot().catch(error => {
    const notice = document.getElementById('connection-notice')!;
    notice.classList.remove('hidden');
    notice.textContent = 'Could not open the game. Close and reopen Kamisado to try again.';
    console.error(error);
});
