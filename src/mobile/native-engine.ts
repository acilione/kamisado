// A private, off-screen runtime shares the web game's rules, worker AI and wire protocol.
// Android and iOS own every visible control, the board, accessibility, gestures and navigation.
import { createLocalHost } from './local-host.js';
import { P2pTransport, type P2pSocketAdapter } from '../client/p2p-transport.js';
import { AutomaticPeer, parseAutomaticInvitation } from '../client/automatic-peer.js';
import { readPeerInvitation } from '../shared/peer-invitation.js';
import { normalizeGameInvitation } from '../shared/invitation-url.js';
import { parseRelayImport } from '../shared/turn-settings.js';
import { createPosition, legalMoves } from '../server/ai/position.js';
import { BOARD_COLORS } from '../shared/constants.js';
import { REALISTIC_COLORS, COLOR_CHARACTER_PATHS } from '../client/realistic-art.js';
import { AI_LEVELS } from '../shared/ai-levels.js';
import type { GameState, CreateGameData, JoinGameResponse, MoveData } from '../shared/types.js';
import type { GameSocket } from '../client/transport.js';
import { create as makeQR } from 'qrcode';

interface NativeCommand {
    action: string; settings: CreateGameData; value: string; move: MoveData;
    relayJson?: string; suspended: boolean; session: string; frame: { kind: string; event: string; data: any; id?: number };
}
declare const AndroidGame: { publish(json: string): void };
function send(kind: string, value: unknown) {
    const packet = JSON.stringify({ kind, value });
    if (typeof AndroidGame !== 'undefined') AndroidGame.publish(packet);
    else window.webkit?.messageHandlers.nativeGame?.postMessage(packet);
}
const host = createLocalHost();
window.__KAMISADO_SOCKET_FACTORY__ = host.connect;
const owner = host.connect();
let client: P2pSocketAdapter = owner;
let guest: P2pTransport | undefined;
let quick: AutomaticPeer | undefined;
let room = '';
let color: string | undefined;
const guests = new Map<string, GameSocket>();
const playerId = crypto.randomUUID();

function update(state: GameState) {
    if (!state || (room && room !== state.id)) return;
    if (!Array.isArray(state.board) || state.board.length !== 8 ||
        !state.board.every((row, r) => Array.isArray(row) && row.length === 8 && row.every((piece, c) =>
            piece === null || (piece && Object.hasOwn(REALISTIC_COLORS, piece.color) &&
                (piece.player === 'white' || piece.player === 'black') && piece.r === r && piece.c === c))) ||
        !state.scores || !state.timer?.remaining || !Array.isArray(state.confirmations)) {
        send('error', 'The host sent an unreadable board.');
        return;
    }
    const legal = state.turn === color && state.roundState === 'playing' && !state.finished
        ? legalMoves(createPosition(state, {})) : [];
    send('board', { state, color, legal });
}
function joined(reply: JoinGameResponse) {
    if (!reply.success || !reply.gameState || !reply.gameId) { send('error', reply.message || 'Game unavailable.'); return;}
    room = reply.gameId;
    color = reply.color;
    update(reply.gameState);
}
function listen(socket: P2pSocketAdapter) {
    socket.on('gameStateUpdate', update);
    socket.on('error', data => send('error', data.message));
    socket.on('playerDisconnected', () => send('notice', 'Your friend disconnected. Waiting for them to rejoin.'));
    socket.on('playerReconnected', () => send('notice', 'Your friend is back.'));
    socket.on('roundTimerStart', data => send('roundDeadline', data.endTime));
    socket.on('lobbyExpired', () => send('menu', 'The lobby is closed.'));
    socket.on('hostStopped', () => send('menu', 'The host ended the game.'));
    socket.on('gameEnded', data => send('notice', data.reason.replaceAll('_', ' ')));
}
listen(owner);
function ready() { send('ready', { squares: BOARD_COLORS, palette: REALISTIC_COLORS, symbols: COLOR_CHARACTER_PATHS, levels: AI_LEVELS.map(p => p.name) }); }
owner.on('connect', ready);

function bridge(cmd: NativeCommand) {
    if (cmd.action === 'connect') {
        if (guests.size >= 8 || guests.has(cmd.session)) return;
        const socket = host.connect();
        guests.set(cmd.session, socket);
        const forward = (frame: unknown) => send('guestFrame', { session: cmd.session, frame });
        socket.on('connect', () => forward({ kind: 'connected' }));
        socket.onAny((event, ...args) => forward({ kind: 'event', event, args }));
    } else if (cmd.action === 'close') {
        guests.get(cmd.session)?.disconnect(); guests.delete(cmd.session);
    } else {
        const f = cmd.frame, socket = guests.get(cmd.session);
        if (!socket || !f || f.kind !== 'request' || !f.data || !room ||
            !['joinGame','checkActiveSession','makeMove','confirmNextRound','fillChoice'].includes(f.event)) return;
        if (f.id !== undefined && (!Number.isSafeInteger(f.id) || f.id <= 0)) return;
        if (f.event !== 'checkActiveSession' && f.data.gameId !== room) return;
        // Guest identities cannot collide with the native owner's private token.
        if (f.event === 'joinGame' || f.event === 'checkActiveSession') {
            if (typeof f.data.playerId !== 'string' || f.data.playerId.length > 110) return;
            f.data.playerId = 'guest:' + f.data.playerId;
        }
        const ack = (data: unknown) => send('guestFrame', { session: cmd.session, frame: { kind:'ack', id:f.id, data } });
        (socket.emit as Function)(f.event, f.data, ...(f.id === undefined ? [] : [ack]));
    }
}
function guestTransport() {
    quick?.close();
    guest?.close();
    const transport = guest = new P2pTransport('guest');
    client = transport.getGuestSocket();
    listen(client);
    client.on('connect', () => client.emit('joinGame', { playerId, gameId: transport.gameId! }, joined));
    transport.onStatus(status => {
        if (status.state !== 'idle') send(status.state === 'error' ? 'error' : 'notice', status.message);
    });
    return transport;
}
let joinAttempt = 0;
async function join(value: string, relayJson?: string) {
    const attempt = ++joinAttempt;
    if (/^https?:/i.test(value)) { send('browser', normalizeGameInvitation(value)); return; }
    const localRelay = relayJson?.trim() ? parseRelayImport(relayJson) : undefined;
    if (value.startsWith('KAMISADO1.')) {
        send('reply', await guestTransport().acceptOffer(value, localRelay));
        return;
    }
    const invite = readPeerInvitation(value);
    if (invite.relay?.expiresAt && invite.relay.expiresAt <= Date.now()) throw Error('This invitation expired.');
    if (invite.relay?.readyAt && invite.relay.readyAt > Date.now()) {
        const delay = invite.relay.readyAt - Date.now();
        if (delay > 180000) throw Error('Check your device clock and invitation.');
        send('notice', 'Waiting for the relay credentials to activate.');
        await new Promise(resolve => setTimeout(resolve, delay));
    }
    if (attempt !== joinAttempt) return;
    const transport = guestTransport();
    const relayOnly = parseAutomaticInvitation(invite.code).relay;
    const relay = invite.relay?.server ?? localRelay;
    if (relayOnly && !relay) throw Error('This host uses TURN. Open Relay settings and paste the relay settings, or ask the host for a link with temporary access.');
    quick = new AutomaticPeer('guest', {
        fallbackRelay: relayOnly ? undefined : relay,
        onConnection: (peer, channel) => transport.acceptChannel(peer, channel),
        onStatus: message => send('notice', message), onError: error => send('error', error.message)
    });
    await quick.join(invite.code, relayOnly ? relay : undefined);
}

async function command(cmd: NativeCommand) {
    switch (cmd.action) {
        case 'ready': if (owner.connected) ready(); break;
        case 'start': owner.emit('createGame', { ...cmd.settings, playerId }, joined); break;
        case 'invite': {
            const link = normalizeGameInvitation(cmd.value + '/game/' + room);
            const grid = makeQR(link).modules;
            send('invitation', { link, size: grid.size, dots: Array.from(grid.data) });
            break;
        }
        case 'join': await join(cmd.value, cmd.relayJson); break;
        case 'move': client.emit('makeMove', { gameId: room, move: cmd.move }); break;
        case 'confirm': client.emit('confirmNextRound', { gameId: room }); break;
        case 'fill': client.emit('fillChoice', { gameId: room, direction: cmd.value === 'left' ? 'left' : 'right' }); break;
        case 'suspend': host.setSuspended(cmd.suspended); break;
        case 'connect': case 'close': case 'send': bridge(cmd); break;
    }
}
Object.assign(window, { gameCommand: (cmd: NativeCommand) => void command(cmd).catch(e => send('error', e.message)) });
