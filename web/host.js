let width = 800;
let height = 600;
const WASM_URL = '/ldlt_brix_web.wasm';

const KEY_CODES = {
  ArrowLeft: 1, ArrowRight: 2, ' ': 3,
  '0': 10, '1': 11, '2': 12, '3': 13, '4': 14,
  '5': 15, '6': 16, '7': 17, '8': 18, '9': 19,
  '+': 20, '-': 21, '*': 22, x: 22, X: 22, '/': 23,
  '=': 24, Enter: 24, Escape: 25, Backspace: 26, '.': 27, ',': 27,
  f: 30, F: 30, n: 31, N: 31, r: 32, R: 32, Tab: 33,
  PageUp: 34, '[': 34, PageDown: 35, ']': 35,
  '{': 36, '<': 36, '}': 37, '>': 37,
  j: 38, J: 38, k: 39, K: 39, i: 40, I: 40,
  Home: 41, End: 42, c: 43, C: 43, m: 44, M: 44,
  ArrowUp: 50, ArrowDown: 51,
  F9: 60, F10: 61, F5: 62, o: 63, O: 63, d: 64, D: 64,
};

const MODS = { Shift: 1, Ctrl: 2, Alt: 4, Meta: 8 };

// Home drawer icon centers (top-left Home button + vertical dock slots)
const HOME_BUTTON = [22, 16];
const DRAWER_APPS = {
  system: [76, 78],
  calc: [76, 160],
  files: [76, 242],
  mines: [76, 324],
  checkers: [76, 406],
  chess: [76, 488],
};

const mainEl = document.querySelector('main');
const primaryCanvas = document.getElementById('screen');

const scenarioEl = document.getElementById('scenario');
const btnBoot = document.getElementById('btn-boot');
const btnStep = document.getElementById('btn-step');
const btnPlay = document.getElementById('btn-play');
const statTicks = document.getElementById('stat-ticks');
const statFrames = document.getElementById('stat-frames');
const statDigest = document.getElementById('stat-digest');
const statAsserts = document.getElementById('stat-asserts');

const vms = [];
let ticks = 0;
let frames = 0;
let assertPassed = 0;
let assertFailed = 0;
let playing = false;
let playTimer = null;
let stepping = false;
let missionsManifest = [];
const missionCache = new Map();
let scenarioSteps = [];
let stepIdx = 0;

// --- Fail-open observer bridge (window.BrixHost) ---
const hostWindow = typeof window !== 'undefined' ? window : null;
const HISTORY_LIMIT = 512;
const subscribers = new Set();
const eventHistory = [];
const matchScoreBook = new Map();
let eventSeq = 0;
let runId = 0;
let controlToken = 0;
let activeScenarioId = scenarioEl?.value || 'desktop';
let activeScenarioName = 'Desktop';
let activeScenarioDescription = '';
let currentStepIndex = 0;
let currentStepContext = null;
let completionEmitted = false;

function clonePlain(value, depth = 0, seen = new WeakMap()) {
  if (value === null) return null;
  const t = typeof value;
  if (t !== 'object') {
    if (t === 'bigint') return value.toString();
    if (t === 'function' || t === 'symbol') return null;
    return value;
  }
  if (depth > 12) return null;
  if (seen.has(value)) return null;
  seen.set(value, true);
  if (Array.isArray(value)) {
    return value.map((item) => clonePlain(item, depth + 1, seen));
  }
  const out = {};
  for (const key of Object.keys(value)) {
    try {
      out[key] = clonePlain(value[key], depth + 1, seen);
    } catch {
      out[key] = null;
    }
  }
  return out;
}

function emit(type, payload) {
  try {
    const envelope = {
      v: 1,
      type,
      seq: ++eventSeq,
      tick: ticks,
      frames,
      stepIndex: currentStepIndex,
      payload: clonePlain(payload),
    };
    try {
      eventHistory.push(clonePlain(envelope));
      while (eventHistory.length > HISTORY_LIMIT) eventHistory.shift();
    } catch {}
    let snapshot = [];
    try {
      snapshot = Array.from(subscribers);
    } catch {}
    for (const fn of snapshot) {
      try {
        const copy = clonePlain(envelope);
        const result = fn(copy);
        if (result && (typeof result === 'object' || typeof result === 'function') && typeof result.then === 'function') {
          try {
            result.then(undefined, () => {});
          } catch {}
        }
      } catch {}
    }
    try {
      if (hostWindow && typeof hostWindow.dispatchEvent === 'function') {
        const Ctor = hostWindow.CustomEvent || (typeof CustomEvent !== 'undefined' ? CustomEvent : null);
        if (typeof Ctor === 'function') {
          const evt = new Ctor('brix:event', { detail: clonePlain(envelope) });
          hostWindow.dispatchEvent(evt);
        }
      }
    } catch {}
  } catch {}
}

function safeEmit(type, payloadOrBuilder) {
  try {
    const payload = typeof payloadOrBuilder === 'function' ? payloadOrBuilder() : payloadOrBuilder;
    if (payload === undefined) return;
    emit(type, payload);
  } catch {}
}

function subscribe(fn) {
  if (typeof fn !== 'function') {
    return function unsubscribe() {};
  }
  try {
    subscribers.add(fn);
    return function unsubscribe() {
      try {
        subscribers.delete(fn);
      } catch {}
    };
  } catch {
    return function unsubscribe() {};
  }
}

function getEvents(limit = 100) {
  try {
    const n = typeof limit === 'number' && Number.isFinite(limit) ? Math.trunc(limit) : 100;
    if (n <= 0) return [];
    return eventHistory.slice(-Math.min(n, HISTORY_LIMIT)).map((item) => clonePlain(item));
  } catch {
    return [];
  }
}

function safeWasm(vm, name, args, fallback) {
  try {
    const fn = vm?.exports?.[name];
    if (typeof fn !== 'function') return fallback;
    const value = fn.apply(vm.exports, args || []);
    return value === undefined ? fallback : value;
  } catch {
    return fallback;
  }
}

function fmtHashHex(hash) {
  try {
    return `0x${(Number(hash) >>> 0).toString(16).padStart(8, '0')}`;
  } catch {
    return '0x00000000';
  }
}

function vmSlot(vm) {
  const id = vm?.id ?? 0;
  return `vm-${String(id).padStart(2, '0')}`;
}

function canvasIdFor(vmOrId) {
  const id = typeof vmOrId === 'object' ? vmOrId?.id : vmOrId;
  return id === 1 ? 'screen' : `screen-vm-${String(id ?? 0).padStart(2, '0')}`;
}

function canvasSelectorFor(vmOrId) {
  return `#${canvasIdFor(vmOrId)}`;
}

function syncVmCanvasAttrs(vm) {
  try {
    if (!vm?.canvas) return;
    const cid = canvasIdFor(vm);
    if (vm.canvas.id !== cid) vm.canvas.id = cid;
    if (typeof vm.canvas.setAttribute === 'function') {
      vm.canvas.setAttribute('data-brix-vm', String(vm.id));
      vm.canvas.setAttribute('data-vm-id', String(vm.id));
      vm.canvas.setAttribute('data-vm-seat', String(Number(vm.mpSeat) || 0));
    }
  } catch {}
}

function readVmHash(vm, kind) {
  try {
    const k = kind || vm?.mpGame;
    if (k === 'checkers') return Number(safeWasm(vm, 'app_checkers_state_hash', [], 0)) >>> 0;
    if (k === 'chess') return Number(safeWasm(vm, 'app_chess_state_hash', [], 0)) >>> 0;
    return Number(safeWasm(vm, 'app_fb_hash', [], 0)) >>> 0;
  } catch {
    return 0;
  }
}

function readVmGameState(vm) {
  const out = {
    hash: 0,
    hashHex: '0x00000000',
    winner: 0,
    turn: 0,
    seq: 0,
    redPieces: 0,
    blackPieces: 0,
    redCaptures: 0,
    blackCaptures: 0,
  };
  try {
    const game = vm?.mpGame || null;
    if (game === 'checkers') {
      out.hash = readVmHash(vm, 'checkers');
      out.turn = Number(safeWasm(vm, 'app_checkers_turn', [], 0)) || 0;
      out.winner = Number(safeWasm(vm, 'app_checkers_winner', [], 0)) || 0;
      out.seq = Number(safeWasm(vm, 'app_checkers_seq', [], 0)) >>> 0;
      const red = Number(safeWasm(vm, 'app_checkers_red_count', [], 0)) || 0;
      const black = Number(safeWasm(vm, 'app_checkers_black_count', [], 0)) || 0;
      out.redPieces = Math.max(0, red);
      out.blackPieces = Math.max(0, black);
      out.redCaptures = Math.max(0, 12 - out.blackPieces);
      out.blackCaptures = Math.max(0, 12 - out.redPieces);
    } else if (game === 'chess') {
      out.hash = readVmHash(vm, 'chess');
      out.turn = Number(safeWasm(vm, 'app_chess_turn', [], 0)) || 0;
      const status = Number(safeWasm(vm, 'app_chess_status', [], 0)) || 0;
      if (status === 2) out.winner = out.turn === 1 ? 2 : 1;
      else if (status === 3 || status === 4) out.winner = 3;
      out.seq = Number(chessMatchSeq.get(vm?.mpMatchId) || 0) >>> 0;
      const white = Number(safeWasm(vm, 'app_chess_white_count', [], 0)) || 0;
      const black = Number(safeWasm(vm, 'app_chess_black_count', [], 0)) || 0;
      out.redPieces = Math.max(0, white);
      out.blackPieces = Math.max(0, black);
      out.redCaptures = Math.max(0, 16 - out.blackPieces);
      out.blackCaptures = Math.max(0, 16 - out.redPieces);
    } else if (game === 'mines') {
      out.turn = Number(safeWasm(vm, 'app_mines_turn', [], 0)) || 0;
      out.winner = Number(safeWasm(vm, 'app_mines_winner', [], 0)) || 0;
      out.seq = Number(safeWasm(vm, 'app_mines_seq', [], 0)) >>> 0;
      out.hash = readVmHash(vm, null);
    } else {
      out.hash = readVmHash(vm, null);
    }
    out.hashHex = fmtHashHex(out.hash);
  } catch {}
  return out;
}

function buildVmDescriptor(vm) {
  if (!vm) return null;
  try {
    const state = readVmGameState(vm);
    const seat = Number(vm.mpSeat) || 0;
    const game = vm.mpGame || null;
    return {
      vmId: vm.id,
      slot: vmSlot(vm),
      name: vm.name ?? vmSlot(vm),
      isPrimary: vms.length > 0 ? vm === vms[0] : vm.id === 1,
      seat,
      matchId: Number(vm.mpMatchId) || 0,
      game,
      color: seat === 1 ? 'red' : seat === 2 ? 'black' : null,
      orientation: seat === 1 ? 'red-bottom' : seat === 2 ? 'black-bottom' : null,
      width: Number(vm.width) || 0,
      height: Number(vm.height) || 0,
      canvasId: canvasIdFor(vm),
      canvasSelector: canvasSelectorFor(vm),
      identity: vm.identity ? clonePlain(vm.identity) : null,
      userName: vm.userName ?? null,
      actorType: vm.actorType ?? null,
      hash: state.hash,
      hashHex: state.hashHex,
      winner: state.winner,
      turn: state.turn,
      seq: state.seq,
      redPieces: state.redPieces,
      blackPieces: state.blackPieces,
      redCaptures: state.redCaptures,
      blackCaptures: state.blackCaptures,
    };
  } catch {
    return {
      vmId: vm.id,
      slot: vmSlot(vm),
      name: vm.name ?? vmSlot(vm),
      isPrimary: vms.length > 0 ? vm === vms[0] : vm.id === 1,
      seat: 0,
      matchId: 0,
      game: null,
      color: null,
      orientation: null,
      width: Number(vm.width) || 0,
      height: Number(vm.height) || 0,
      canvasId: canvasIdFor(vm),
      canvasSelector: canvasSelectorFor(vm),
      identity: null,
      userName: null,
      actorType: null,
      hash: 0,
      hashHex: '0x00000000',
      winner: 0,
      turn: 0,
      seq: 0,
      redPieces: 0,
      blackPieces: 0,
      redCaptures: 0,
      blackCaptures: 0,
    };
  }
}

function buildMatches() {
  try {
    const groups = new Map();
    for (const vm of vms) {
      const matchId = Number(vm.mpMatchId) || 0;
      const game = vm.mpGame || null;
      if (!matchId || !game) continue;
      const key = `${game}:${matchId}`;
      let group = groups.get(key);
      if (!group) {
        group = { matchId, game, vms: [] };
        groups.set(key, group);
      }
      group.vms.push(vm);
    }
    const matches = [];
    for (const group of groups.values()) {
      const descriptors = group.vms.map((vm) => buildVmDescriptor(vm));
      const hashes = descriptors.map((d) => d.hashHex);
      const converged = descriptors.length > 0 && descriptors.every((d) => d.hash === descriptors[0].hash);
      matches.push({
        matchId: group.matchId,
        game: group.game,
        vmIds: group.vms.map((vm) => vm.id),
        hashes,
        converged,
      });
    }
    return matches;
  } catch {
    return [];
  }
}

function getSnapshot() {
  try {
    const split = Boolean(mainEl?.classList?.contains?.('split'));
    return {
      v: 1,
      scenarioId: activeScenarioId,
      name: activeScenarioName,
      description: activeScenarioDescription,
      scenarioName: activeScenarioName,
      playing: Boolean(playing),
      ticks,
      frames,
      stepIndex: stepIdx,
      stepCount: scenarioSteps.length,
      assertPassed,
      assertFailed,
      split,
      layout: split ? 'split' : 'single',
      vmCount: vms.length,
      runId,
      vms: vms.map((vm) => buildVmDescriptor(vm)),
      matches: buildMatches(),
    };
  } catch {
    return {
      v: 1,
      scenarioId: activeScenarioId,
      name: activeScenarioName,
      description: activeScenarioDescription,
      scenarioName: activeScenarioName,
      playing: Boolean(playing),
      ticks,
      frames,
      stepIndex: stepIdx,
      stepCount: scenarioSteps.length,
      assertPassed,
      assertFailed,
      split: false,
      layout: 'single',
      vmCount: 0,
      runId,
      vms: [],
      matches: [],
    };
  }
}

function resizeVmCanvas(vm, w, h) {
  vm.width = w;
  vm.height = h;
  vm.canvas.width = w;
  vm.canvas.height = h;
  vm.canvas.style.width = `${w}px`;
  vm.canvas.style.aspectRatio = `${w} / ${h}`;
  vm.imageData = vm.ctx.createImageData(w, h);
  syncVmCanvasAttrs(vm);
  safeEmit('vm:resize', () => ({
    vmId: vm.id,
    width: vm.width,
    height: vm.height,
    canvasId: canvasIdFor(vm),
    canvasSelector: canvasSelectorFor(vm),
  }));
}

function updateAssertStatus() {
  if (!statAsserts) return;
  const total = assertPassed + assertFailed;
  if (total === 0) {
    statAsserts.textContent = '—';
    statAsserts.style.color = '';
    return;
  }
  statAsserts.textContent = assertFailed === 0
    ? `${assertPassed}/${total} PASS`
    : `${assertPassed} pass, ${assertFailed} FAIL`;
  statAsserts.style.color = assertFailed === 0 ? '#4ade80' : '#f87171';
}

function updateTelemetry() {
  statTicks.textContent = String(ticks);
  statFrames.textContent = String(frames);
  const primary = vms[0];
  if (primary?.exports?.app_state_digest) {
    const digest = primary.exports.app_state_digest();
    statDigest.textContent = `0x${BigInt.asUintN(64, digest).toString(16).padStart(16, '0')}`;
  } else {
    statDigest.textContent = '—';
  }
}

function blitVm(vm) {
  if (!vm?.exports) return;
  const ptr = vm.exports.app_fb_ptr ? vm.exports.app_fb_ptr() : vm.exports.app_framebuffer();
  const len = vm.exports.app_fb_len ? vm.exports.app_fb_len() : vm.width * vm.height * 4;
  const mem = new Uint8Array(vm.exports.memory.buffer, ptr, len);
  vm.imageData.data.set(mem);
  vm.ctx.putImageData(vm.imageData, 0, 0);
  frames += 1;
}

function renderAndBlit() {
  for (const vm of vms) {
    if (!vm.exports) continue;
    vm.exports.app_render();
    blitVm(vm);
  }
  updateTelemetry();
}

async function instantiateWasm() {
  if (WebAssembly.instantiateStreaming) {
    try {
      const { instance } = await WebAssembly.instantiateStreaming(fetch(WASM_URL), {});
      return instance.exports;
    } catch {
      // Fallback if server sends non-wasm MIME type
    }
  }
  const res = await fetch(WASM_URL);
  if (!res.ok) throw new Error(`Failed to fetch ${WASM_URL}: ${res.status}`);
  const bytes = await res.arrayBuffer();
  const { instance } = await WebAssembly.instantiate(bytes, {});
  return instance.exports;
}

function stopPlay(reason = 'stop') {
  const wasPlaying = playing;
  playing = false;
  if (playTimer !== null) {
    clearInterval(playTimer);
    playTimer = null;
  }
  if (btnPlay) {
    btnPlay.textContent = 'Play';
    btnPlay.classList.remove('active');
  }
  if (wasPlaying) {
    safeEmit('play:pause', () => ({ reason, tick: ticks, stepIndex: currentStepIndex }));
  }
}

let manifestPromise = null;

async function loadManifest() {
  if (missionsManifest.length > 0) return;
  if (manifestPromise) return manifestPromise;
  manifestPromise = (async () => {
    const res = await fetch('/missions/manifest.json');
    if (!res.ok) throw new Error(`Failed to fetch /missions/manifest.json: ${res.status}`);
    const list = await res.json();
    missionsManifest = list;
    for (const m of missionsManifest) {
      const opt = document.createElement('option');
      opt.value = m.id;
      opt.textContent = m.name;
      scenarioEl.appendChild(opt);
    }
  })();
  try {
    await manifestPromise;
  } finally {
    manifestPromise = null;
  }
}

async function loadScenario(id, expectedRun) {
  stepIdx = 0;
  scenarioSteps = [];
  activeScenarioName = '';
  activeScenarioDescription = '';
  if (!id || id === 'desktop') {
    activeScenarioName = 'Desktop';
    activeScenarioDescription = '';
    return true;
  }
  const entry = missionsManifest.find((m) => m.id === id);
  if (!entry) {
    activeScenarioName = id;
    activeScenarioDescription = '';
    return true;
  }
  if (!missionCache.has(id)) {
    const res = await fetch(`/missions/${entry.file}`);
    if (!res.ok) throw new Error(`Failed to fetch /missions/${entry.file}: ${res.status}`);
    const data = await res.json();
    if (expectedRun !== undefined && expectedRun !== runId) return false;
    missionCache.set(id, data);
  }
  if (expectedRun !== undefined && expectedRun !== runId) return false;
  const data = missionCache.get(id);
  scenarioSteps = Array.isArray(data.steps) ? data.steps : [];
  activeScenarioName = data.name || entry.name || id;
  activeScenarioDescription = data.description || entry.description || '';
  return true;
}

function attachVmInput(vm) {
  if (vm._inputAttached) return;
  vm._inputAttached = true;

  const coords = (event) => {
    const rect = vm.canvas.getBoundingClientRect();
    return {
      x: Math.floor(((event.clientX - rect.left) / rect.width) * vm.width),
      y: Math.floor(((event.clientY - rect.top) / rect.height) * vm.height),
    };
  };

  vm.canvas.addEventListener('pointerdown', (event) => {
    vm.canvas.focus();
    if (!vm.exports) return;
    const { x, y } = coords(event);
    vm.exports.app_click(x, y);
    relayMoves(vm);
    renderAndBlit();
  });

  vm.canvas.addEventListener('keydown', (event) => {
    const code = KEY_CODES[event.key];
    if (code === undefined) return;
    event.preventDefault();
    if (!vm.exports) return;
    const mods =
      (event.shiftKey ? MODS.Shift : 0) |
      (event.ctrlKey ? MODS.Ctrl : 0) |
      (event.altKey ? MODS.Alt : 0) |
      (event.metaKey ? MODS.Meta : 0);
    if (vm.exports.app_key_mods) {
      vm.exports.app_key_mods(code, mods);
    } else if (vm.exports.app_key) {
      vm.exports.app_key(code);
    }
    relayMoves(vm);
    renderAndBlit();
  });
}

function resolveVm(targetVm, forBoot = false) {
  if (!targetVm || targetVm === 'active') return vms[0] || null;
  const t = String(targetVm).toLowerCase();
  if (t === 'p1' || t === 'seat1' || t === 'seat-1' || t === 'vm-01' || t === 'vm1') {
    return vms[0] || null;
  }
  if (t === 'p2' || t === 'seat2' || t === 'seat-2' || t === 'vm-02' || t === 'vm2') {
    return vms[1] || null;
  }
  if (t === 'p3' || t === 'seat3' || t === 'seat-3' || t === 'vm-03' || t === 'vm3') {
    return vms[2] || null;
  }
  if (t === 'p4' || t === 'seat4' || t === 'seat-4' || t === 'vm-04' || t === 'vm4') {
    return vms[3] || null;
  }
  return vms.find((v) => v.name.toLowerCase() === t) || (forBoot ? null : vms[0] || null);
}

function applyBootIdentity(vm, opts) {
  try {
    if (!opts || typeof opts !== 'object') return;
    if (opts.name) vm.name = opts.name;
    if (opts.identity !== undefined) vm.identity = clonePlain(opts.identity);
    if (opts.userName !== undefined) {
      vm.userName = opts.userName;
    } else if (opts.identity && typeof opts.identity === 'object' && opts.identity.name !== undefined && vm.userName == null) {
      vm.userName = opts.identity.name;
    }
    if (opts.actorType !== undefined) {
      vm.actorType = opts.actorType;
    } else if (opts.identity && typeof opts.identity === 'object' && opts.identity.type !== undefined && vm.actorType == null) {
      vm.actorType = opts.identity.type;
    }
  } catch {}
}

async function bootVm(existingVm, w, h, name, opts = {}, ctx = {}) {
  const expectedRun = ctx.run;
  const targetVmLabel = ctx.targetVm ?? 'active';
  if (expectedRun !== undefined && expectedRun !== runId) return null;
  let vm = existingVm;
  const reused = Boolean(existingVm);
  if (!vm) {
    const idx = vms.length;
    const canvas = idx === 0 ? primaryCanvas : document.createElement('canvas');
    if (idx > 0) {
      canvas.tabIndex = 0;
      mainEl.appendChild(canvas);
    }
    vm = {
      id: idx + 1,
      name: name || `vm-0${idx + 1}`,
      canvas,
      ctx: canvas.getContext('2d', { alpha: false }),
      imageData: null,
      width: w,
      height: h,
      exports: null,
      mpSeat: 0,
      mpMatchId: 0,
      mpGame: null,
      identity: null,
      userName: null,
      actorType: null,
      _inputAttached: false,
    };
    vms.push(vm);
    syncVmCanvasAttrs(vm);
    attachVmInput(vm);
  } else {
    if (name) vm.name = name;
    // Clear stale multiplayer/identity bookkeeping when a VM is reused for a new boot/run.
    vm.mpSeat = 0;
    vm.mpMatchId = 0;
    vm.mpGame = null;
    vm.identity = null;
    vm.userName = null;
    vm.actorType = null;
    syncVmCanvasAttrs(vm);
    if (vm.exports?.app_destroy) {
      vm.exports.app_destroy();
    }
  }
  applyBootIdentity(vm, opts);

  const exported = await instantiateWasm();
  if (expectedRun !== undefined && expectedRun !== runId) return null;
  vm.exports = exported;
  if (!vm.exports.app_init(w, h)) {
    throw new Error(`app_init(${w}, ${h}) failed for ${vm.name}`);
  }
  const actualW = vm.exports.app_width ? vm.exports.app_width() : w;
  const actualH = vm.exports.app_height ? vm.exports.app_height() : h;
  resizeVmCanvas(vm, actualW, actualH);
  if (expectedRun !== undefined && expectedRun !== runId) return null;
  syncVmCanvasAttrs(vm);
  safeEmit('vm:boot', () => {
    const descriptor = buildVmDescriptor(vm);
    return {
      ...descriptor,
      reused,
      targetVm: targetVmLabel,
      identity: vm.identity ? clonePlain(vm.identity) : null,
      userName: vm.userName ?? null,
      actorType: vm.actorType ?? null,
    };
  });
  return vm;
}

const chessMatchSeq = new Map();

function decodeCheckersTx(lo, hi) {
  const action = lo & 0x0f;
  if (action !== 1) return null;
  const seat = (lo >>> 4) & 0x0f;
  const hopCount = (lo >>> 8) & 0x0f;
  if (hopCount < 2 || hopCount > 7) return null;
  const isJump = ((lo >>> 12) & 1) === 1;
  const raw = [
    (lo >>> 16) & 0x1f,
    (lo >>> 21) & 0x1f,
    (lo >>> 26) & 0x1f,
    hi & 0x1f,
    (hi >>> 6) & 0x1f,
    (hi >>> 12) & 0x1f,
    (hi >>> 18) & 0x1f,
  ];
  const hops = raw.slice(0, hopCount);
  const from = hops[0];
  const to = hops[hopCount - 1];
  const move = hops.map((sq) => String(sq + 1)).join(isJump ? 'x' : '-');
  return {
    action,
    seat,
    hopCount,
    isJump,
    hops,
    from,
    to,
    move,
    captures: isJump ? hopCount - 1 : 0,
  };
}

function squareName(idx) {
  const file = idx & 7;
  const rank = (idx >>> 3) & 7;
  return `${String.fromCharCode(97 + file)}${rank + 1}`;
}

function decodeChessTx(word) {
  const action = word & 0x0f;
  if (action !== 1) return null;
  const promo = (word >>> 4) & 0x07;
  const seat = (word >>> 8) & 0xff;
  const from = (word >>> 16) & 0xff;
  const to = (word >>> 24) & 0xff;
  const promoMap = { 2: 'n', 3: 'b', 4: 'r', 5: 'q' };
  const move = `${squareName(from)}${squareName(to)}${promoMap[promo] || ''}`;
  return {
    action,
    promo,
    seat,
    from,
    to,
    move,
    hops: [from, to],
    hopCount: 1,
    isJump: false,
  };
}

function emitMoveEvent(sourceVm, game, matchId, seq, seat, decoded, peers, sourceState) {
  try {
    const appliedAll = peers.every((p) => p.applied);
    const converged = appliedAll && peers.every((p) => p.hash === sourceState.hash);
    const stepContext = currentStepContext;
    const stepIndex = stepContext ? stepContext.stepIndex : currentStepIndex;
    const desc = stepContext?.desc ?? '';
    const source = stepContext ? 'step' : 'ui';
    let captures = Number(decoded.captures) || 0;
    if (game === 'chess') {
      const prev = matchScoreBook.get(`${game}:${matchId}`);
      if (prev) {
        captures = seat === 1
          ? Math.max(0, sourceState.redCaptures - prev.redCaptures)
          : Math.max(0, sourceState.blackCaptures - prev.blackCaptures);
      } else {
        captures = 0;
      }
    }
    const movePayload = {
      game,
      matchId,
      seq,
      seat,
      vmId: sourceVm.id,
      vmName: sourceVm.name,
      move: decoded.move,
      from: decoded.from,
      to: decoded.to,
      hops: decoded.hops.slice(),
      hopCount: decoded.hopCount,
      isJump: Boolean(decoded.isJump),
      captures,
      hash: sourceState.hash,
      hashHex: sourceState.hashHex,
      turn: sourceState.turn,
      winner: sourceState.winner,
      redPieces: sourceState.redPieces,
      blackPieces: sourceState.blackPieces,
      redCaptures: sourceState.redCaptures,
      blackCaptures: sourceState.blackCaptures,
      peers: peers.map((p) => ({ ...p })),
      appliedAll,
      converged,
      stepIndex,
      desc,
      source,
    };
    safeEmit('move', movePayload);
    emitScoreDelta(sourceVm, movePayload, sourceState);
  } catch {}
}

function emitScoreDelta(sourceVm, movePayload, sourceState) {
  try {
    const game = movePayload.game;
    const matchId = movePayload.matchId;
    const key = `${game}:${matchId}`;
    let prev = matchScoreBook.get(key);
    if (!prev) {
      const initial = game === 'chess'
        ? { redPieces: 16, blackPieces: 16, redCaptures: 0, blackCaptures: 0 }
        : { redPieces: 12, blackPieces: 12, redCaptures: 0, blackCaptures: 0 };
      prev = initial;
    }
    const cur = {
      redPieces: sourceState.redPieces,
      blackPieces: sourceState.blackPieces,
      redCaptures: sourceState.redCaptures,
      blackCaptures: sourceState.blackCaptures,
    };
    const delta = {
      redPieces: cur.redPieces - prev.redPieces,
      blackPieces: cur.blackPieces - prev.blackPieces,
      redCaptures: cur.redCaptures - prev.redCaptures,
      blackCaptures: cur.blackCaptures - prev.blackCaptures,
      captures: Number(movePayload.captures) || 0,
    };
    matchScoreBook.set(key, { ...cur });
    safeEmit('score:delta', () => ({
      game,
      matchId,
      vmId: sourceVm.id,
      seat: movePayload.seat,
      seq: movePayload.seq,
      move: movePayload.move,
      scoringMode: 'pieces',
      redPieces: cur.redPieces,
      blackPieces: cur.blackPieces,
      redCaptures: cur.redCaptures,
      blackCaptures: cur.blackCaptures,
      delta,
      advantage: cur.redPieces - cur.blackPieces,
      winner: movePayload.winner,
    }));
  } catch {}
}

function emitMinesScoreDelta(sourceVm, matchId, seq, seat, action, cell) {
  try {
    const key = `mines:${matchId}`;
    const p1Score = Number(safeWasm(sourceVm, 'app_mines_p1_score', [], 0)) || 0;
    const p2Score = Number(safeWasm(sourceVm, 'app_mines_p2_score', [], 0)) || 0;
    const winner = Number(safeWasm(sourceVm, 'app_mines_winner', [], 0)) || 0;
    const prev = matchScoreBook.get(key) || { redPieces: 0, blackPieces: 0, p1Score: 0, p2Score: 0 };
    const prevP1 = Number(prev.p1Score ?? prev.redPieces ?? 0) || 0;
    const prevP2 = Number(prev.p2Score ?? prev.blackPieces ?? 0) || 0;
    const cur = {
      redPieces: p1Score,
      blackPieces: p2Score,
      redCaptures: 0,
      blackCaptures: 0,
      p1Score,
      p2Score,
    };
    matchScoreBook.set(key, cur);
    const dP1 = p1Score - prevP1;
    const dP2 = p2Score - prevP2;
    const move = `${action === 1 ? 'flag' : 'reveal'}:${cell}`;
    safeEmit('score:delta', () => ({
      game: 'mines',
      matchId,
      vmId: sourceVm.id,
      seat,
      seq,
      move,
      scoringMode: 'points',
      redPieces: p1Score,
      blackPieces: p2Score,
      redCaptures: 0,
      blackCaptures: 0,
      p1Score,
      p2Score,
      delta: {
        redPieces: dP1,
        blackPieces: dP2,
        redCaptures: 0,
        blackCaptures: 0,
        captures: 0,
        p1Score: dP1,
        p2Score: dP2,
      },
      advantage: p1Score - p2Score,
      winner,
    }));
  } catch {}
}

function relayMoves(sourceVm) {
  if (!sourceVm?.exports || !sourceVm.mpMatchId) return;
  if (sourceVm.mpGame === 'checkers' && sourceVm.exports.app_checkers_tx_pending) {
    while (sourceVm.exports.app_checkers_tx_pending() > 0) {
      const lo = sourceVm.exports.app_checkers_take_tx_lo() >>> 0;
      const hi = sourceVm.exports.app_checkers_take_tx_hi() >>> 0;
      const seq = sourceVm.exports.app_checkers_seq() >>> 0;
      const peers = [];
      for (const peer of vms) {
        if (peer !== sourceVm && peer.mpMatchId === sourceVm.mpMatchId) {
          let applied = false;
          if (peer.exports?.app_checkers_apply_rx) {
            applied = Boolean(peer.exports.app_checkers_apply_rx(seq, sourceVm.mpSeat, 1, lo, hi));
          }
          const hash = readVmHash(peer, 'checkers');
          peers.push({ vmId: peer.id, matched: true, applied, hash, hashHex: fmtHashHex(hash) });
        }
      }
      try {
        const decoded = decodeCheckersTx(lo, hi);
        if (decoded) {
          const sourceState = readVmGameState(sourceVm);
          emitMoveEvent(sourceVm, 'checkers', sourceVm.mpMatchId, seq, sourceVm.mpSeat || decoded.seat, decoded, peers, sourceState);
        }
      } catch {}
    }
  } else if (sourceVm.mpGame === 'mines' && sourceVm.exports.app_mines_tx_pending && sourceVm.exports.app_mines_take_tx) {
    while (sourceVm.exports.app_mines_tx_pending() > 0) {
      const packed = sourceVm.exports.app_mines_take_tx() >>> 0;
      const action = packed & 0xff;
      const cell = (packed >>> 8) & 0xff;
      const seat = ((packed >>> 16) & 0xff) || sourceVm.mpSeat || 1;
      const maxStrikes = ((packed >>> 24) & 0xff) || 1;
      const seed = sourceVm.exports.app_mines_seed ? (sourceVm.exports.app_mines_seed() >>> 0) : 42;
      const seq = sourceVm.exports.app_mines_seq ? (sourceVm.exports.app_mines_seq() >>> 0) : 1;
      for (const peer of vms) {
        if (peer !== sourceVm && peer.mpMatchId === sourceVm.mpMatchId && peer.exports?.app_mines_apply_rx) {
          peer.exports.app_mines_apply_rx(seq, seat, action, cell, seed, maxStrikes);
        }
      }
      if (action === 0 || action === 1) {
        emitMinesScoreDelta(sourceVm, sourceVm.mpMatchId, seq, seat, action, cell);
      }
    }
  } else if (sourceVm.mpGame === 'chess' && sourceVm.exports.app_chess_tx_pending && sourceVm.exports.app_chess_take_tx) {
    while (sourceVm.exports.app_chess_tx_pending() > 0) {
      const word = sourceVm.exports.app_chess_take_tx() >>> 0;
      const action = word & 0x0f;
      const promo = (word >>> 4) & 0x07;
      const seat = ((word >>> 8) & 0xff) || sourceVm.mpSeat || 1;
      const from = (word >>> 16) & 0xff;
      const to = (word >>> 24) & 0xff;
      const seq = sourceVm.exports.app_chess_seq
        ? (sourceVm.exports.app_chess_seq() >>> 0)
        : ((chessMatchSeq.get(sourceVm.mpMatchId) || 0) + 1);
      chessMatchSeq.set(sourceVm.mpMatchId, seq);
      const peers = [];
      for (const peer of vms) {
        if (peer !== sourceVm && peer.mpMatchId === sourceVm.mpMatchId) {
          let applied = false;
          if (peer.exports?.app_chess_apply_rx) {
            applied = Boolean(peer.exports.app_chess_apply_rx(seq, seat, action, from, to, promo));
          }
          const hash = readVmHash(peer, 'chess');
          peers.push({ vmId: peer.id, matched: true, applied, hash, hashHex: fmtHashHex(hash) });
        }
      }
      try {
        const decoded = decodeChessTx(word);
        if (decoded) {
          const sourceState = readVmGameState(sourceVm);
          emitMoveEvent(sourceVm, 'chess', sourceVm.mpMatchId, seq, seat, decoded, peers, sourceState);
        }
      } catch {}
    }
  }
}

function getVmHash(vm, kind) {
  if (!vm?.exports) return 0;
  if (kind === 'checkers') return Number(safeWasm(vm, 'app_checkers_state_hash', [], 0)) >>> 0;
  if (kind === 'chess') return Number(safeWasm(vm, 'app_chess_state_hash', [], 0)) >>> 0;
  return Number(safeWasm(vm, 'app_fb_hash', [], 0)) >>> 0;
}

function emitAssertEvent(pass, desc, detail, meta, stopped) {
  safeEmit(pass ? 'assert:pass' : 'assert:fail', () => ({
    pass: Boolean(pass),
    desc: desc ?? '',
    detail: detail ?? '',
    assertType: meta?.assertType ?? null,
    kind: meta?.kind ?? null,
    targetVm: meta?.targetVm ?? null,
    vmId: meta?.vmId ?? null,
    expected: meta?.expected ?? null,
    actual: meta?.actual ?? null,
    peerVmId: meta?.peerVmId ?? null,
    stepIndex: currentStepIndex,
    assertPassed,
    assertFailed,
    stopped: Boolean(stopped),
  }));
}

function recordAssert(pass, desc, detail, meta = {}) {
  const wasPlaying = playing;
  if (pass) {
    assertPassed += 1;
  } else {
    assertFailed += 1;
    console.error(`Assert failed (${desc}): ${detail}`);
    stopPlay('assert-fail');
  }
  updateAssertStatus();
  emitAssertEvent(pass, desc, detail, meta, !pass && wasPlaying);
}

function stepTargetLabel(s) {
  if (!s || s.targetVm === undefined || s.targetVm === null || s.targetVm === '') return 'active';
  return String(s.targetVm);
}

async function boot(reason = 'boot') {
  const myRun = ++runId;
  completionEmitted = false;
  stopPlay(reason === 'reset' ? 'reset' : reason);
  if (myRun !== runId) return false;
  const previousScenarioId = activeScenarioId;
  const selectedId = scenarioEl?.value || activeScenarioId || 'desktop';
  ticks = 0;
  frames = 0;
  assertPassed = 0;
  assertFailed = 0;
  stepIdx = 0;
  currentStepIndex = 0;
  currentStepContext = null;
  matchScoreBook.clear();
  updateAssertStatus();
  if (mainEl?.classList) mainEl.classList.remove('split');
  while (vms.length > 1) {
    const extra = vms.pop();
    if (extra.exports?.app_destroy) extra.exports.app_destroy();
    const removed = {
      vmId: extra.id,
      name: extra.name,
      canvasId: canvasIdFor(extra),
      canvasSelector: canvasSelectorFor(extra),
    };
    extra.canvas.remove();
    safeEmit('vm:removed', removed);
  }
  safeEmit('scenario:reset', () => ({
    reason,
    previousScenarioId,
    scenarioId: selectedId,
    ticks: 0,
    frames: 0,
    assertPassed: 0,
    assertFailed: 0,
    split: false,
    vmCount: vms.length,
  }));
  if (myRun !== runId) return false;
  try {
    await loadManifest();
    if (myRun !== runId) return false;
    const vm = await bootVm(vms[0] || null, 800, 600, undefined, {}, { run: myRun, targetVm: 'vm-01' });
    if (myRun !== runId) return false;
    if (!vm) return false;
    const loaded = await loadScenario(selectedId, myRun);
    if (myRun !== runId) return false;
    if (!loaded) return false;
    activeScenarioId = selectedId;
    renderAndBlit();
    if (myRun !== runId) return false;
    safeEmit('scenario:start', () => ({
      scenarioId: activeScenarioId,
      name: activeScenarioName,
      description: activeScenarioDescription,
      stepCount: scenarioSteps.length,
      stepIndex: 0,
      vms: vms.map((item) => buildVmDescriptor(item)),
    }));
    return myRun === runId;
  } catch (err) {
    if (myRun === runId) throw err;
    return false;
  }
}

async function executeStep(s, ctx = {}) {
  if (!s) return;
  const targetLabel = stepTargetLabel(s);
  const vm = resolveVm(s.targetVm, s.action === 'boot');
  if (s.action === 'boot') {
    const name = s.opts?.name || s.targetVm;
    let target = vm;
    if (!target && vms.length === 1 && vms[0].name === 'vm-01' && name) {
      target = vms[0];
    }
    const w = s.opts?.width ?? target?.width ?? 800;
    const h = s.opts?.height ?? target?.height ?? 600;
    await bootVm(target, w, h, name, s.opts || {}, { run: ctx.run ?? runId, targetVm: targetLabel });
    return;
  }
  if (s.action === 'setSplitView') {
    const enabled = s.enabled !== false;
    mainEl.classList.toggle('split', enabled);
    safeEmit('layout:split', () => ({
      enabled,
      layout: enabled ? 'split' : 'single',
      vmCount: vms.length,
      canvases: vms.map((item) => ({
        vmId: item.id,
        name: item.name,
        seat: Number(item.mpSeat) || 0,
        color: Number(item.mpSeat) === 1 ? 'red' : Number(item.mpSeat) === 2 ? 'black' : null,
        canvasId: canvasIdFor(item),
        canvasSelector: canvasSelectorFor(item),
        width: item.width,
        height: item.height,
      })),
    }));
    return;
  }
  const exports = vm?.exports;
  if (!exports) return;
  switch (s.action) {
    case 'openApp': {
      const coords = DRAWER_APPS[s.slot];
      if (coords) {
        exports.app_click(HOME_BUTTON[0], HOME_BUTTON[1]);
        exports.app_click(coords[0], coords[1]);
      }
      safeEmit('app:open', () => ({
        vmId: vm.id,
        targetVm: targetLabel,
        slot: s.slot ?? null,
        activeApp: Number(safeWasm(vm, 'app_selected', [], 0)) || 0,
        canvasSelector: canvasSelectorFor(vm),
      }));
      break;
    }
    case 'click':
      if (typeof s.x === 'number' && typeof s.y === 'number') {
        exports.app_click(s.x, s.y);
        relayMoves(vm);
      }
      break;
    case 'key':
      if (typeof s.code === 'number') {
        if (exports.app_key_mods) exports.app_key_mods(s.code, s.mods ?? 0);
        else if (exports.app_key) exports.app_key(s.code);
        relayMoves(vm);
      }
      break;
    case 'assert': {
      const type = s.assertType;
      if (!type) break;
      const kind = s.kind ?? vm.mpGame ?? null;
      const baseMeta = {
        assertType: type,
        kind,
        targetVm: targetLabel,
        vmId: vm.id,
        expected: s.expected,
        peerVmId: null,
      };
      if (type === 'mines_p1_score_gt' || type === 'mines_p2_score_gt') {
        const fn = type === 'mines_p1_score_gt' ? exports.app_mines_p1_score : exports.app_mines_p2_score;
        const actual = typeof fn === 'function' ? fn() : 0;
        recordAssert(actual > s.expected, s.desc ?? type, `expected > ${s.expected}, got ${actual}`, { ...baseMeta, actual });
        break;
      }
      const isNot = type.endsWith('_not');
      const fnName = isNot ? type.slice(0, -4) : type;
      const fn = exports[fnName] || exports[`app_${fnName}`];
      if (typeof fn !== 'function') {
        recordAssert(false, s.desc ?? type, `missing export ${fnName}`, { ...baseMeta, actual: null });
        break;
      }
      const actual = fn();
      const pass = isNot ? actual !== s.expected : actual === s.expected;
      recordAssert(pass, s.desc ?? type, `expected ${isNot ? 'not ' : ''}${s.expected}, got ${actual}`, { ...baseMeta, actual });
      break;
    }
    case 'seedMines': {
      const seed = s.seed ?? 42;
      const maxStrikes = s.maxStrikes ?? 1;
      if (exports.app_mines_set_mp) {
        const enabled = s.enabled ?? 0;
        exports.app_mines_set_mp(enabled, 1, 1, seed, maxStrikes);
      }
      break;
    }
    case 'clickCell': {
      const row = s.row;
      const col = s.col;
      if (typeof row !== 'number' || typeof col !== 'number') break;
      let clickX = null;
      let clickY = null;
      if (exports.app_semantic_coord) {
        const cellId = row * 8 + col;
        const packed = exports.app_semantic_coord(4, cellId) >>> 0;
        if (packed !== 0) {
          clickX = packed >> 16;
          clickY = packed & 0xFFFF;
        }
      }
      if (clickX == null || clickY == null) {
        const cell = 72;
        const gap = 4;
        const boardX = 134;
        const boardY = 42;
        const titleH = 32;
        clickX = boardX + col * (cell + gap) + Math.floor(cell / 2);
        clickY = titleH + boardY + row * (cell + gap) + Math.floor(cell / 2);
      }
      exports.app_click(clickX, clickY);
      relayMoves(vm);
      break;
    }
    case 'clickSquare': {
      const sq = s.square;
      let sqId = typeof s.id === 'number' ? s.id : null;
      if (sqId == null && typeof sq === 'string') {
        const file = sq.toLowerCase().charCodeAt(0) - 97;
        const rank = parseInt(sq[1], 10) - 1;
        if (file >= 0 && file < 8 && rank >= 0 && rank < 8) {
          sqId = rank * 8 + file;
        }
      }
      if (sqId == null) break;
      let clickX = s.x;
      let clickY = s.y;
      if (exports.app_semantic_coord) {
        const kind = s.game === 'checkers' ? 3 : 2;
        const packed = exports.app_semantic_coord(kind, sqId) >>> 0;
        if (packed !== 0) {
          clickX = packed >> 16;
          clickY = packed & 0xFFFF;
        }
      }
      if (clickX != null && clickY != null) {
        exports.app_click(clickX, clickY);
        relayMoves(vm);
      }
      break;
    }
    case 'assertStatus': {
      const expected = s.status;
      const wasPlaying = playing;
      let actual = 'UNKNOWN';
      const sel = exports.app_selected ? exports.app_selected() : 0;
      if (sel === 4) {
        const fb = exports.app_fb_ptr ? exports.app_fb_ptr() : exports.app_framebuffer();
        const mem = new Uint8Array(exports.memory.buffer);
        const cell6Off = fb + (110 * width + 626) * 4;
        const r = mem[cell6Off];
        const g = mem[cell6Off + 1];
        const b = mem[cell6Off + 2];
        actual = (r > 200 && g > 150 && b > 150) ? 'EXPLODED' : 'PLAYING';
      }
      const pass = actual === expected;
      if (pass) {
        assertPassed += 1;
      } else {
        assertFailed += 1;
        console.error(`AssertStatus failed (${s.desc ?? expected}): expected '${expected}', got '${actual}'`);
        stopPlay('assert-fail');
      }
      updateAssertStatus();
      emitAssertEvent(
        pass,
        s.desc ?? expected,
        `expected '${expected}', got '${actual}'`,
        {
          assertType: 'assertStatus',
          kind: s.kind ?? vm.mpGame ?? null,
          targetVm: targetLabel,
          vmId: vm.id,
          expected,
          actual,
          peerVmId: null,
        },
        !pass && wasPlaying,
      );
      break;
    }
    case 'configureMatch': {
      vm.mpGame = s.game || 'checkers';
      vm.mpMatchId = s.matchId || 1;
      vm.mpSeat = s.seat || 1;
      const difficulty = s.difficulty ?? 1;
      const seed = vm.mpGame === 'mines' ? (s.seed ?? 42) : null;
      const maxStrikes = vm.mpGame === 'mines' ? (s.maxStrikes ?? 1) : null;
      if (vm.mpGame === 'checkers' && exports.app_checkers_set_mp) {
        exports.app_checkers_set_mp(1, vm.mpMatchId, vm.mpSeat, s.difficulty ?? 1);
      } else if (vm.mpGame === 'chess' && exports.app_chess_set_mp) {
        exports.app_chess_set_mp(1, vm.mpMatchId, vm.mpSeat, s.difficulty ?? 1);
      } else if (vm.mpGame === 'mines' && exports.app_mines_set_mp) {
        exports.app_mines_set_mp(1, vm.mpMatchId, vm.mpSeat, s.seed ?? 42, s.maxStrikes ?? 1);
      }
      syncVmCanvasAttrs(vm);
      try {
        if (vm.mpGame === 'mines') {
          const p1Score = Number(safeWasm(vm, 'app_mines_p1_score', [], 0)) || 0;
          const p2Score = Number(safeWasm(vm, 'app_mines_p2_score', [], 0)) || 0;
          matchScoreBook.set(`${vm.mpGame}:${vm.mpMatchId}`, {
            redPieces: p1Score,
            blackPieces: p2Score,
            redCaptures: 0,
            blackCaptures: 0,
            p1Score,
            p2Score,
          });
        } else {
          const state = readVmGameState(vm);
          matchScoreBook.set(`${vm.mpGame}:${vm.mpMatchId}`, {
            redPieces: state.redPieces,
            blackPieces: state.blackPieces,
            redCaptures: state.redCaptures,
            blackCaptures: state.blackCaptures,
          });
        }
      } catch {}
      safeEmit('match:configure', () => ({
        vmId: vm.id,
        name: vm.name,
        targetVm: targetLabel,
        game: vm.mpGame,
        matchId: vm.mpMatchId,
        seat: vm.mpSeat,
        difficulty,
        seed,
        maxStrikes,
        color: vm.mpSeat === 1 ? 'red' : vm.mpSeat === 2 ? 'black' : null,
        orientation: vm.mpSeat === 1 ? 'red-bottom' : vm.mpSeat === 2 ? 'black-bottom' : null,
        canvasSelector: canvasSelectorFor(vm),
      }));
      break;
    }
    case 'assertTurn': {
      const actualTurn = vm.mpGame === 'chess'
        ? exports.app_chess_turn?.()
        : vm.mpGame === 'mines'
          ? exports.app_mines_turn?.()
          : exports.app_checkers_turn?.();
      recordAssert(
        actualTurn === s.seat,
        s.desc ?? 'assertTurn',
        `expected seat ${s.seat}, got ${actualTurn}`,
        {
          assertType: 'assertTurn',
          kind: s.kind ?? vm.mpGame ?? null,
          targetVm: targetLabel,
          vmId: vm.id,
          expected: s.seat,
          actual: actualTurn ?? null,
          peerVmId: null,
        },
      );
      break;
    }
    case 'assertHash': {
      const currentHash = getVmHash(vm, s.kind);
      const kind = s.kind ?? vm.mpGame ?? null;
      if (s.compareToVm) {
        const peer = resolveVm(s.compareToVm);
        const peerHash = getVmHash(peer, s.kind);
        recordAssert(
          Boolean(peer?.exports) && currentHash === peerHash,
          s.desc ?? 'assertHash',
          `${vm.name} (0x${currentHash.toString(16)}) vs ${s.compareToVm} (0x${peerHash.toString(16)})`,
          {
            assertType: 'assertHash',
            kind,
            targetVm: targetLabel,
            vmId: vm.id,
            expected: peer?.exports ? peerHash : null,
            actual: currentHash,
            peerVmId: peer?.id ?? null,
          },
        );
      } else if (s.expectedHash != null) {
        recordAssert(
          currentHash === s.expectedHash,
          s.desc ?? 'assertHash',
          `expected 0x${s.expectedHash.toString(16)}, got 0x${currentHash.toString(16)}`,
          {
            assertType: 'assertHash',
            kind,
            targetVm: targetLabel,
            vmId: vm.id,
            expected: s.expectedHash,
            actual: currentHash,
            peerVmId: null,
          },
        );
      }
      break;
    }
    case 'wait':
    case 'assertState':
    case 'snapshot':
    case 'splitSnapshot':
    default:
      break;
  }
}

function buildScenarioCompletePayload() {
  const lastIndex = Math.min(stepIdx, scenarioSteps.length) - 1;
  const lastStep = lastIndex >= 0 ? scenarioSteps[lastIndex] : null;
  return {
    scenarioId: activeScenarioId,
    name: activeScenarioName || activeScenarioId || '',
    status: assertFailed > 0 ? 'failed' : 'passed',
    totalSteps: scenarioSteps.length,
    stepsExecuted: Math.min(stepIdx, scenarioSteps.length),
    finalStepDesc: lastStep?.desc ?? '',
    ticks,
    frames,
    assertPassed,
    assertFailed,
    vms: vms.map((vm) => buildVmDescriptor(vm)),
    matches: buildMatches(),
  };
}

async function step() {
  if (stepping || vms.length === 0) return;
  const myRun = runId;
  stepping = true;
  try {
    ticks += 1;
    let executedIndex = null;
    let executedStep = null;

    if (stepIdx < scenarioSteps.length) {
      const idx = stepIdx;
      const s = scenarioSteps[stepIdx++];
      executedIndex = idx;
      executedStep = s;
      currentStepIndex = idx;
      const targetVm = stepTargetLabel(s);
      const stepContext = {
        stepIndex: idx,
        action: s.action ?? '',
        targetVm,
        desc: s.desc ?? '',
      };
      currentStepContext = stepContext;
      safeEmit('step:begin', () => ({
        stepIndex: idx,
        action: s.action ?? '',
        targetVm,
        desc: s.desc ?? '',
        tick: ticks,
      }));
      if (myRun !== runId) return;
      try {
        await executeStep(s, { ...stepContext, run: myRun });
      } finally {
        if (currentStepContext === stepContext) currentStepContext = null;
      }
      if (myRun !== runId) return;
    }
    for (const vm of vms) {
      if (!vm.exports) continue;
      if (vm.exports.app_checkers_ai_pending?.() > 0) {
        vm.exports.app_checkers_step_ai?.();
      }
      if (vm.exports.app_chess_ai_pending?.() > 0) {
        vm.exports.app_chess_step_ai?.();
      }
      if (vm.exports.app_tick) vm.exports.app_tick();
    }
    renderAndBlit();
    if (myRun !== runId) return;

    if (executedStep) {
      safeEmit('step:complete', () => ({
        stepIndex: executedIndex,
        action: executedStep.action ?? '',
        targetVm: stepTargetLabel(executedStep),
        desc: executedStep.desc ?? '',
        stepsExecuted: stepIdx,
        stepCount: scenarioSteps.length,
        tick: ticks,
        frames,
        assertPassed,
        assertFailed,
      }));
      if (myRun !== runId) return;
    }

    if (playing && scenarioSteps.length > 0 && stepIdx >= scenarioSteps.length) {
      stopPlay('scenario-complete');
      if (myRun !== runId) return;
    }

    currentStepIndex = stepIdx;
    safeEmit('tick', () => ({
      tick: ticks,
      frames,
      stepIndex: stepIdx,
      stepCount: scenarioSteps.length,
      playing,
      assertPassed,
      assertFailed,
      scenarioId: activeScenarioId,
    }));
    if (myRun !== runId) return;

    if (executedStep && scenarioSteps.length > 0 && stepIdx >= scenarioSteps.length && !completionEmitted) {
      completionEmitted = true;
      safeEmit('scenario:complete', buildScenarioCompletePayload);
    }
  } finally {
    stepping = false;
  }
}

function togglePlay(reason = 'pause') {
  if (playing) {
    stopPlay(reason);
    return;
  }
  playing = true;
  btnPlay.textContent = 'Pause';
  btnPlay.classList.add('active');
  playTimer = setInterval(step, 250);
}

async function controlStartScenario(id) {
  const token = ++controlToken;
  const requestedId = typeof id === 'string' ? id.trim() : String(id ?? '');
  try {
    await loadManifest();
    if (token !== controlToken) {
      return { scenarioId: activeScenarioId, playing: Boolean(playing) };
    }
    const entry = missionsManifest.find((m) => m.id === requestedId);
    if (!entry) {
      throw new Error(`Unknown scenario: ${requestedId}`);
    }
    try {
      scenarioEl.value = requestedId;
    } catch {}
    if (token !== controlToken) {
      return { scenarioId: activeScenarioId, playing: Boolean(playing) };
    }
    const ok = await boot('startScenario');
    if (token !== controlToken) {
      return { scenarioId: activeScenarioId, playing: Boolean(playing) };
    }
    if (!ok) {
      return { scenarioId: activeScenarioId, playing: Boolean(playing) };
    }
    if (!playing) togglePlay('resume');
    return { scenarioId: requestedId, playing: Boolean(playing) };
  } catch (err) {
    throw new Error(String(err?.message || err));
  }
}

function controlPause() {
  try {
    if (playing) stopPlay('pause');
  } catch {}
}

function controlResume() {
  try {
    if (!playing) togglePlay('resume');
  } catch {}
}

async function controlReset() {
  try {
    const id = scenarioEl?.value || activeScenarioId || 'desktop';
    const ok = await boot('reset');
    return {
      scenarioId: ok ? activeScenarioId : (scenarioEl?.value || activeScenarioId || id),
      playing: Boolean(playing),
    };
  } catch (err) {
    return {
      scenarioId: scenarioEl?.value || activeScenarioId || null,
      playing: Boolean(playing),
      error: String(err?.message || err),
    };
  }
}

async function controlStep() {
  try {
    await step();
  } catch {}
}

const controlApi = Object.freeze({
  startScenario: controlStartScenario,
  pause: controlPause,
  resume: controlResume,
  reset: controlReset,
  step: controlStep,
});

const brixHost = Object.freeze({
  version: 1,
  subscribe,
  getEvents,
  getSnapshot,
  control: controlApi,
});

try {
  if (hostWindow) {
    try {
      Object.defineProperty(hostWindow, 'BrixHost', {
        value: brixHost,
        writable: false,
        enumerable: true,
        configurable: false,
      });
    } catch {
      hostWindow.BrixHost = brixHost;
    }
  }
} catch {}

scenarioEl.addEventListener('change', () => boot('scenario-change'));
btnBoot.addEventListener('click', () => boot('boot'));
btnStep.addEventListener('click', step);
btnPlay.addEventListener('click', () => togglePlay('pause'));

boot('boot').catch((err) => console.error(err));
