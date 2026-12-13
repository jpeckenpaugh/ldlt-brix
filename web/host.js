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

function resizeVmCanvas(vm, w, h) {
  vm.width = w;
  vm.height = h;
  vm.canvas.width = w;
  vm.canvas.height = h;
  vm.canvas.style.width = `${w}px`;
  vm.canvas.style.aspectRatio = `${w} / ${h}`;
  vm.imageData = vm.ctx.createImageData(w, h);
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

function stopPlay() {
  playing = false;
  if (playTimer !== null) {
    clearInterval(playTimer);
    playTimer = null;
  }
  btnPlay.textContent = 'Play';
  btnPlay.classList.remove('active');
}

async function loadManifest() {
  if (missionsManifest.length > 0) return;
  const res = await fetch('/missions/manifest.json');
  if (!res.ok) throw new Error(`Failed to fetch /missions/manifest.json: ${res.status}`);
  missionsManifest = await res.json();
  for (const m of missionsManifest) {
    const opt = document.createElement('option');
    opt.value = m.id;
    opt.textContent = m.name;
    scenarioEl.appendChild(opt);
  }
}

async function loadScenario(id) {
  stepIdx = 0;
  scenarioSteps = [];
  if (!id || id === 'desktop') return;
  const entry = missionsManifest.find((m) => m.id === id);
  if (!entry) return;
  if (!missionCache.has(id)) {
    const res = await fetch(`/missions/${entry.file}`);
    if (!res.ok) throw new Error(`Failed to fetch /missions/${entry.file}: ${res.status}`);
    missionCache.set(id, await res.json());
  }
  const data = missionCache.get(id);
  scenarioSteps = Array.isArray(data.steps) ? data.steps : [];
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

async function bootVm(existingVm, w, h, name) {
  let vm = existingVm;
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
      _inputAttached: false,
    };
    vms.push(vm);
    attachVmInput(vm);
  } else {
    if (name) vm.name = name;
    if (vm.exports?.app_destroy) {
      vm.exports.app_destroy();
    }
  }

  vm.exports = await instantiateWasm();
  if (!vm.exports.app_init(w, h)) {
    throw new Error(`app_init(${w}, ${h}) failed for ${vm.name}`);
  }
  const actualW = vm.exports.app_width ? vm.exports.app_width() : w;
  const actualH = vm.exports.app_height ? vm.exports.app_height() : h;
  resizeVmCanvas(vm, actualW, actualH);
  return vm;
}

const chessMatchSeq = new Map();

function relayMoves(sourceVm) {
  if (!sourceVm?.exports || !sourceVm.mpMatchId) return;
  if (sourceVm.mpGame === 'checkers' && sourceVm.exports.app_checkers_tx_pending) {
    while (sourceVm.exports.app_checkers_tx_pending() > 0) {
      const lo = sourceVm.exports.app_checkers_take_tx_lo() >>> 0;
      const hi = sourceVm.exports.app_checkers_take_tx_hi() >>> 0;
      const seq = sourceVm.exports.app_checkers_seq() >>> 0;
      for (const peer of vms) {
        if (peer !== sourceVm && peer.mpMatchId === sourceVm.mpMatchId && peer.exports?.app_checkers_apply_rx) {
          peer.exports.app_checkers_apply_rx(seq, sourceVm.mpSeat, 1, lo, hi);
        }
      }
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
      for (const peer of vms) {
        if (peer !== sourceVm && peer.mpMatchId === sourceVm.mpMatchId && peer.exports?.app_chess_apply_rx) {
          peer.exports.app_chess_apply_rx(seq, seat, action, from, to, promo);
        }
      }
    }
  }
}

function getVmHash(vm, kind) {
  if (!vm?.exports) return 0;
  if (kind === 'checkers' && vm.exports.app_checkers_state_hash) {
    return vm.exports.app_checkers_state_hash() >>> 0;
  }
  if (kind === 'chess' && vm.exports.app_chess_state_hash) {
    return vm.exports.app_chess_state_hash() >>> 0;
  }
  return vm.exports.app_fb_hash ? (vm.exports.app_fb_hash() >>> 0) : 0;
}

function recordAssert(pass, desc, detail) {
  if (pass) {
    assertPassed += 1;
  } else {
    assertFailed += 1;
    console.error(`Assert failed (${desc}): ${detail}`);
    stopPlay();
  }
  updateAssertStatus();
}

async function boot() {
  stopPlay();
  ticks = 0;
  frames = 0;
  assertPassed = 0;
  assertFailed = 0;
  stepIdx = 0;
  updateAssertStatus();
  mainEl.classList.remove('split');
  while (vms.length > 1) {
    const extra = vms.pop();
    if (extra.exports?.app_destroy) extra.exports.app_destroy();
    extra.canvas.remove();
  }
  await loadManifest();
  await bootVm(vms[0] || null, 800, 600);
  await loadScenario(scenarioEl.value);
  renderAndBlit();
}

async function executeStep(s) {
  if (!s) return;
  const vm = resolveVm(s.targetVm, s.action === 'boot');
  if (s.action === 'boot') {
    const name = s.opts?.name || s.targetVm;
    let target = vm;
    if (!target && vms.length === 1 && vms[0].name === 'vm-01' && name) {
      target = vms[0];
    }
    const w = s.opts?.width ?? target?.width ?? 800;
    const h = s.opts?.height ?? target?.height ?? 600;
    await bootVm(target, w, h, name);
    return;
  }
  if (s.action === 'setSplitView') {
    mainEl.classList.toggle('split', s.enabled !== false);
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
      if (type === 'mines_p1_score_gt' || type === 'mines_p2_score_gt') {
        const fn = type === 'mines_p1_score_gt' ? exports.app_mines_p1_score : exports.app_mines_p2_score;
        const actual = typeof fn === 'function' ? fn() : 0;
        recordAssert(actual > s.expected, s.desc ?? type, `expected > ${s.expected}, got ${actual}`);
        break;
      }
      const isNot = type.endsWith('_not');
      const fnName = isNot ? type.slice(0, -4) : type;
      const fn = exports[fnName] || exports[`app_${fnName}`];
      if (typeof fn !== 'function') {
        recordAssert(false, s.desc ?? type, `missing export ${fnName}`);
        break;
      }
      const actual = fn();
      const pass = isNot ? actual !== s.expected : actual === s.expected;
      recordAssert(pass, s.desc ?? type, `expected ${isNot ? 'not ' : ''}${s.expected}, got ${actual}`);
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
      if (actual === expected) {
        assertPassed += 1;
      } else {
        assertFailed += 1;
        console.error(`AssertStatus failed (${s.desc ?? expected}): expected '${expected}', got '${actual}'`);
        stopPlay();
      }
      updateAssertStatus();
      break;
    }
    case 'configureMatch': {
      vm.mpGame = s.game || 'checkers';
      vm.mpMatchId = s.matchId || 1;
      vm.mpSeat = s.seat || 1;
      if (vm.mpGame === 'checkers' && exports.app_checkers_set_mp) {
        exports.app_checkers_set_mp(1, vm.mpMatchId, vm.mpSeat, s.difficulty ?? 1);
      } else if (vm.mpGame === 'chess' && exports.app_chess_set_mp) {
        exports.app_chess_set_mp(1, vm.mpMatchId, vm.mpSeat, s.difficulty ?? 1);
      } else if (vm.mpGame === 'mines' && exports.app_mines_set_mp) {
        exports.app_mines_set_mp(1, vm.mpMatchId, vm.mpSeat, s.seed ?? 42, s.maxStrikes ?? 1);
      }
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
      );
      break;
    }
    case 'assertHash': {
      const currentHash = getVmHash(vm, s.kind);
      if (s.compareToVm) {
        const peer = resolveVm(s.compareToVm);
        const peerHash = getVmHash(peer, s.kind);
        recordAssert(
          Boolean(peer?.exports) && currentHash === peerHash,
          s.desc ?? 'assertHash',
          `${vm.name} (0x${currentHash.toString(16)}) vs ${s.compareToVm} (0x${peerHash.toString(16)})`,
        );
      } else if (s.expectedHash != null) {
        recordAssert(
          currentHash === s.expectedHash,
          s.desc ?? 'assertHash',
          `expected 0x${s.expectedHash.toString(16)}, got 0x${currentHash.toString(16)}`,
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

async function step() {
  if (stepping || vms.length === 0) return;
  stepping = true;
  try {
    ticks += 1;

    if (stepIdx < scenarioSteps.length) {
      await executeStep(scenarioSteps[stepIdx++]);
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

    if (playing && scenarioSteps.length > 0 && stepIdx >= scenarioSteps.length) {
      stopPlay();
    }
  } finally {
    stepping = false;
  }
}

function togglePlay() {
  if (playing) {
    stopPlay();
    return;
  }
  playing = true;
  btnPlay.textContent = 'Pause';
  btnPlay.classList.add('active');
  playTimer = setInterval(step, 250);
}

scenarioEl.addEventListener('change', () => boot());
btnBoot.addEventListener('click', () => boot());
btnStep.addEventListener('click', step);
btnPlay.addEventListener('click', togglePlay);

boot().catch((err) => console.error(err));
