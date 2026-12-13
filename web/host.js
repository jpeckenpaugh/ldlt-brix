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

const canvas = document.getElementById('screen');
const ctx = canvas.getContext('2d', { alpha: false });
let imageData = ctx.createImageData(width, height);

const scenarioEl = document.getElementById('scenario');
const btnBoot = document.getElementById('btn-boot');
const btnStep = document.getElementById('btn-step');
const btnPlay = document.getElementById('btn-play');
const statTicks = document.getElementById('stat-ticks');
const statFrames = document.getElementById('stat-frames');
const statDigest = document.getElementById('stat-digest');
const statAsserts = document.getElementById('stat-asserts');

let exports = null;
let ticks = 0;
let frames = 0;
let assertPassed = 0;
let assertFailed = 0;
let playing = false;
let playTimer = null;
let missionsManifest = [];
const missionCache = new Map();
let scenarioSteps = [];
let stepIdx = 0;

function resizeCanvas(w, h) {
  width = w;
  height = h;
  canvas.width = w;
  canvas.height = h;
  canvas.style.width = `${w}px`;
  canvas.style.aspectRatio = `${w} / ${h}`;
  imageData = ctx.createImageData(w, h);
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
  if (exports?.app_state_digest) {
    const digest = exports.app_state_digest();
    statDigest.textContent = `0x${BigInt.asUintN(64, digest).toString(16).padStart(16, '0')}`;
  } else {
    statDigest.textContent = '—';
  }
}

function blit() {
  if (!exports) return;
  const ptr = exports.app_fb_ptr ? exports.app_fb_ptr() : exports.app_framebuffer();
  const len = exports.app_fb_len ? exports.app_fb_len() : width * height * 4;
  const mem = new Uint8Array(exports.memory.buffer, ptr, len);
  imageData.data.set(mem);
  ctx.putImageData(imageData, 0, 0);
  frames += 1;
  updateTelemetry();
}

function renderAndBlit() {
  if (!exports) return;
  exports.app_render();
  blit();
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

async function boot() {
  stopPlay();
  ticks = 0;
  frames = 0;
  assertPassed = 0;
  assertFailed = 0;
  stepIdx = 0;
  updateAssertStatus();
  await loadManifest();
  if (exports?.app_destroy) exports.app_destroy();
  exports = await instantiateWasm();
  if (!exports.app_init(width, height)) {
    throw new Error(`app_init(${width}, ${height}) failed`);
  }
  const actualW = exports.app_width ? exports.app_width() : width;
  const actualH = exports.app_height ? exports.app_height() : height;
  resizeCanvas(actualW, actualH);
  await loadScenario(scenarioEl.value);
  renderAndBlit();
}

function executeStep(s) {
  if (!exports || !s) return;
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
      }
      break;
    case 'key':
      if (typeof s.code === 'number') {
        if (exports.app_key_mods) exports.app_key_mods(s.code, s.mods ?? 0);
        else if (exports.app_key) exports.app_key(s.code);
      }
      break;
    case 'boot': {
      const w = s.opts?.width ?? width;
      const h = s.opts?.height ?? height;
      if (exports.app_destroy) exports.app_destroy();
      if (!exports.app_init(w, h)) {
        throw new Error(`app_init(${w}, ${h}) failed`);
      }
      const actualW = exports.app_width ? exports.app_width() : w;
      const actualH = exports.app_height ? exports.app_height() : h;
      resizeCanvas(actualW, actualH);
      break;
    }
    case 'assert': {
      const type = s.assertType;
      if (!type) break;
      const isNot = type.endsWith('_not');
      const fnName = isNot ? type.slice(0, -4) : type;
      const fn = exports[fnName] || exports[`app_${fnName}`];
      if (typeof fn !== 'function') {
        assertFailed += 1;
        console.error(`Assert failed (${s.desc ?? type}): missing export ${fnName}`);
        updateAssertStatus();
        stopPlay();
        break;
      }
      const actual = fn();
      const pass = isNot ? actual !== s.expected : actual === s.expected;
      if (pass) {
        assertPassed += 1;
      } else {
        assertFailed += 1;
        console.error(
          `Assert failed (${s.desc ?? type}): expected ${isNot ? 'not ' : ''}${s.expected}, got ${actual}`,
        );
        stopPlay();
      }
      updateAssertStatus();
      break;
    }
    case 'wait':
    case 'assertState':
    case 'assertStatus':
    case 'assertTurn':
    case 'assertHash':
    case 'snapshot':
    case 'splitSnapshot':
    case 'seedMines':
    case 'configureMatch':
    case 'setSplitView':
    case 'clickCell':
    case 'clickSquare':
    default:
      break;
  }
}

function step() {
  if (!exports) return;
  ticks += 1;

  if (stepIdx < scenarioSteps.length) {
    executeStep(scenarioSteps[stepIdx++]);
  }
  if (exports.app_checkers_ai_pending?.() > 0) {
    exports.app_checkers_step_ai?.();
  }

  if (exports.app_tick) exports.app_tick();
  renderAndBlit();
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

function canvasCoords(event) {
  const rect = canvas.getBoundingClientRect();
  const x = Math.floor(((event.clientX - rect.left) / rect.width) * width);
  const y = Math.floor(((event.clientY - rect.top) / rect.height) * height);
  return [Math.max(0, Math.min(width - 1, x)), Math.max(0, Math.min(height - 1, y))];
}

canvas.addEventListener('click', (event) => {
  if (!exports) return;
  canvas.focus();
  const [x, y] = canvasCoords(event);
  if (exports.app_click(x, y) !== 0) renderAndBlit();
});

canvas.addEventListener('pointermove', (event) => {
  if (!exports) return;
  const [x, y] = canvasCoords(event);
  if (exports.app_pointer_move(x, y) !== 0) renderAndBlit();
});

canvas.addEventListener('pointerleave', () => {
  if (!exports) return;
  if (exports.app_pointer_leave() !== 0) renderAndBlit();
});

canvas.addEventListener('keydown', (event) => {
  if (!exports) return;
  const code = KEY_CODES[event.key];
  if (code == null) return;
  const mods =
    (event.shiftKey ? MODS.Shift : 0) |
    (event.ctrlKey ? MODS.Ctrl : 0) |
    (event.altKey ? MODS.Alt : 0) |
    (event.metaKey ? MODS.Meta : 0);
  if (exports.app_key_mods(code, mods) !== 0) {
    event.preventDefault();
    renderAndBlit();
  }
});

scenarioEl.addEventListener('change', () => boot());
btnBoot.addEventListener('click', () => boot());
btnStep.addEventListener('click', step);
btnPlay.addEventListener('click', togglePlay);

boot().catch((err) => console.error(err));
