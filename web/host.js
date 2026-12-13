const WIDTH = 800;
const HEIGHT = 600;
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

// Home drawer icon centers at 800x600 (top-left Home button + drawer/dock)
const HOME_BUTTON = [22, 16];
const DRAWER_APPS = {
  mines: [152, 232],
  checkers: [76, 406],
  chess: [352, 232],
};

// Legal Checkers opening moves in Pass & Play mode (800x600, TITLE_H=32, board=(24,100), cell=54)
function boardSquareCoords(row, col) {
  return [24 + col * 54 + 27, 100 + row * 54 + 27];
}

const CHECKERS_OPENING_MOVES = [
  boardSquareCoords(5, 0), // Select Red piece at (5, 0) [sq 21]
  boardSquareCoords(4, 1), // Move to (4, 1) [sq 17]
  boardSquareCoords(2, 1), // Select Black piece at (2, 1) [sq 9]
  boardSquareCoords(3, 0), // Move to (3, 0) [sq 13]
  boardSquareCoords(5, 2), // Select Red piece at (5, 2) [sq 22]
  boardSquareCoords(4, 3), // Move to (4, 3) [sq 18]
  boardSquareCoords(2, 3), // Select Black piece at (2, 3) [sq 10]
  boardSquareCoords(3, 2), // Move to (3, 2) [sq 14]
];

const canvas = document.getElementById('screen');
const ctx = canvas.getContext('2d', { alpha: false });
const imageData = ctx.createImageData(WIDTH, HEIGHT);

const scenarioEl = document.getElementById('scenario');
const btnBoot = document.getElementById('btn-boot');
const btnStep = document.getElementById('btn-step');
const btnPlay = document.getElementById('btn-play');
const statTicks = document.getElementById('stat-ticks');
const statFrames = document.getElementById('stat-frames');
const statDigest = document.getElementById('stat-digest');

let exports = null;
let ticks = 0;
let frames = 0;
let playing = false;
let playTimer = null;
let checkersMoveIdx = 0;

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
  const len = exports.app_fb_len ? exports.app_fb_len() : WIDTH * HEIGHT * 4;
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

function openScenario(name) {
  if (!exports) return;
  checkersMoveIdx = 0;
  if (name === 'desktop') return;

  const coords = DRAWER_APPS[name];
  if (!coords) return;
  exports.app_click(HOME_BUTTON[0], HOME_BUTTON[1]);
  exports.app_click(coords[0], coords[1]);
  renderAndBlit();
}

async function boot() {
  stopPlay();
  ticks = 0;
  frames = 0;
  checkersMoveIdx = 0;
  if (exports?.app_destroy) exports.app_destroy();
  exports = await instantiateWasm();
  if (!exports.app_init(WIDTH, HEIGHT)) {
    throw new Error('app_init(800, 600) failed');
  }
  renderAndBlit();
  openScenario(scenarioEl.value);
}

function tryRandomCheckersMove() {
  if (!exports?.app_state_digest) return false;
  const squares = [];
  for (let r = 0; r < 8; r++) {
    for (let c = 0; c < 8; c++) {
      if ((r + c) % 2 === 1) squares.push([r, c]);
    }
  }
  for (let i = squares.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [squares[i], squares[j]] = [squares[j], squares[i]];
  }

  const dirs = [[-1, -1], [-1, 1], [1, -1], [1, 1]];
  const before = exports.app_state_digest();

  for (const [r, c] of squares) {
    const [sx, sy] = boardSquareCoords(r, c);
    for (const dist of [2, 1]) {
      for (const [dr, dc] of dirs) {
        const nr = r + dr * dist;
        const nc = c + dc * dist;
        if (nr < 0 || nr >= 8 || nc < 0 || nc >= 8) continue;
        const [dx, dy] = boardSquareCoords(nr, nc);
        exports.app_click(sx, sy);
        exports.app_click(dx, dy);
        if (exports.app_state_digest() !== before) {
          return true;
        }
      }
    }
  }
  return false;
}

function step() {
  if (!exports) return;
  ticks += 1;

  if (scenarioEl.value === 'checkers') {
    if (exports.app_checkers_ai_pending?.() > 0) {
      exports.app_checkers_step_ai();
    } else if (checkersMoveIdx < CHECKERS_OPENING_MOVES.length) {
      const [x, y] = CHECKERS_OPENING_MOVES[checkersMoveIdx++];
      exports.app_click(x, y);
    } else {
      tryRandomCheckersMove();
    }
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
  const x = Math.floor(((event.clientX - rect.left) / rect.width) * WIDTH);
  const y = Math.floor(((event.clientY - rect.top) / rect.height) * HEIGHT);
  return [Math.max(0, Math.min(WIDTH - 1, x)), Math.max(0, Math.min(HEIGHT - 1, y))];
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
