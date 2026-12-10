export const desktopOrigin = 'kamisado-shell://desktop';

export function inDesktopShell(): boolean {
    return location.hostname === '127.0.0.1' && window.parent !== window &&
        location.ancestorOrigins?.length === 1 && location.ancestorOrigins[0] === desktopOrigin;
}
