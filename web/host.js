(() => {
  const WASM_URL = '/ldlt_brix_web.wasm';
  const TICK_HZ = 60;
  const RENDER_HZ = 10;
  const BOARD_CELLS = 8;
  const TITLE_H = 32;

  // Scripted Checkers opening moves for Step / Play demo scenarios.
  const SCENARIOS = {
    '1p': [
      [0, 5, 0, 4, 1],
      [0, 5, 2, 4, 3],
      [0, 5, 4, 4, 5],
      [0, 5, 6, 4, 7],
    ],
    '2p': [
      [0, 5, 0, 4, 1],
      [1, 2, 1, 3, 0],
      [0, 5, 2, 4, 3],
      [1, 2, 3, 3, 2],
    ],
  };

  const canvas = document.getElementById('fb-canvas');
  const ctx = canvas.getContext('2d');
  const statusPill = document.getElementById('status-pill');
  const hintEl = document.getElementById('selection-hint');

  const btnBoot = document.getElementById('btn-boot');
  const btnReset = document.getElementById('btn-reset');
  const btnStep = document.getElementById('btn-step');
  const btnPlay = document.getElementById('btn-play');
  const btnPause = document.getElementById('btn-pause');
  const scenarioSelect = document.getElementById('scenario-select');

  const telTicks = document.getElementById('tel-ticks');
  const telFrames = document.getElementById('tel-frames');
  const telSeat = document.getElementById('tel-seat');
  const telDigest = document.getElementById('tel-digest');

  let wasm = null;
  let tickTimer = null;
  let renderTimer = null;
  let playTimer = null;
  let ticks = 0;
  let frames = 0;
  let activeSeat = 0;
  let scriptIndex = 0;
  let selectedCell = null;

  async function loadWasm() {
    const imports = {};
    if (WebAssembly.instantiateStreaming) {
      try {
        const res = await WebAssembly.instantiateStreaming(fetch(WASM_URL), imports);
        return res.instance.exports;
      } catch (_err) {
        // Fallback when server MIME or streaming fails.
      }
    }
    const resp = await fetch(WASM_URL);
    if (!resp.ok) {
      throw new Error(`failed to fetch ${WASM_URL}: ${resp.status}`);
    }
    const bytes = await resp.arrayBuffer();
    const res = await WebAssembly.instantiate(bytes, imports);
    return res.instance.exports;
  }

  function blitFramebuffer() {
    if (!wasm) return;
    const ptr = wasm.app_fb_ptr();
    const len = wasm.app_fb_len();
    const width = wasm.app_width();
    const height = wasm.app_height();

    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width;
      canvas.height = height;
    }

    const view = new Uint8ClampedArray(wasm.memory.buffer, ptr, len);
    const img = new ImageData(new Uint8ClampedArray(view), width, height);
    ctx.putImageData(img, 0, 0);
  }

  function updateTelemetry() {
    telTicks.textContent = String(ticks);
    telFrames.textContent = String(frames);
    if (wasm && typeof wasm.app_active_seat === 'function') {
      activeSeat = wasm.app_active_seat();
    }
    telSeat.textContent = String(activeSeat);
    if (wasm && typeof wasm.app_state_digest === 'function') {
      const digest = BigInt.asUintN(64, BigInt(wasm.app_state_digest()));
      telDigest.textContent = `0x${digest.toString(16).padStart(16, '0')}`;
    }
  }

  function renderFrame() {
    if (!wasm) return;
    if (typeof wasm.app_render === 'function') {
      wasm.app_render();
    }
    blitFramebuffer();
    frames += 1;
    updateTelemetry();
  }

  function boardSquareCoords(row, col) {
    const clientW = canvas.width || 800;
    const clientH = Math.max((canvas.height || 600) - TITLE_H, 1);
    const maxBoardH = clientH - 44;
    const maxBoardW = Math.floor((clientW * 3) / 5) - 44;
    const avail = Math.max(Math.min(maxBoardH, maxBoardW), 200);
    const maxCell = clientW >= 1440 || clientH >= 900 ? 116 : 74;
    const cell = Math.max(24, Math.min(Math.floor(avail / BOARD_CELLS), maxCell));
    const gridPx = BOARD_CELLS * cell;
    const maxInfo = clientW >= 1440 ? 420 : 360;
    const infoW = Math.max(200, Math.min(clientW - gridPx - 96, maxInfo));
    const totalW = gridPx + 48 + infoW;
    const boardX = Math.max(Math.floor((clientW - totalW) / 2), 16);
    const boardY = TITLE_H + Math.max(Math.floor((clientH - gridPx) / 2), 12);
    const x = boardX + col * cell + Math.floor(cell / 2);
    const y = boardY + row * cell + Math.floor(cell / 2);
    return [x, y];
  }

  function executeStep(seat, fromRow, fromCol, toRow, toCol) {
    if (!wasm) return;
    if (typeof wasm.app_click === 'function') {
      const [fx, fy] = boardSquareCoords(fromRow, fromCol);
      const [tx, ty] = boardSquareCoords(toRow, toCol);
      wasm.app_click(fx, fy);
      wasm.app_click(tx, ty);
    }
    if (scenarioSelect.value === '2p') {
      activeSeat = seat === 0 ? 1 : 0;
    }
    renderFrame();
  }

  function stepScenario() {
    if (!wasm) return;
    const script = SCENARIOS[scenarioSelect.value] || SCENARIOS['1p'];
    if (scriptIndex < script.length) {
      const [seat, fromRow, fromCol, toRow, toCol] = script[scriptIndex];
      scriptIndex += 1;
      executeStep(seat, fromRow, fromCol, toRow, toCol);
      return;
    }
    wasm.app_tick();
    ticks += 1;
    renderFrame();
  }

  function startLoops() {
    if (tickTimer !== null) return;
    tickTimer = setInterval(() => {
      if (!wasm) return;
      wasm.app_tick();
      ticks += 1;
      if (ticks % 6 === 0) {
        updateTelemetry();
      }
    }, 1000 / TICK_HZ);

    renderTimer = setInterval(() => {
      renderFrame();
    }, 1000 / RENDER_HZ);

    playTimer = setInterval(() => {
      const script = SCENARIOS[scenarioSelect.value] || SCENARIOS['1p'];
      if (scriptIndex < script.length) {
        stepScenario();
      } else if (playTimer !== null) {
        clearInterval(playTimer);
        playTimer = null;
      }
    }, 600);

    btnPlay.disabled = true;
    btnPause.disabled = false;
  }

  function stopLoops() {
    if (tickTimer !== null) {
      clearInterval(tickTimer);
      tickTimer = null;
    }
    if (renderTimer !== null) {
      clearInterval(renderTimer);
      renderTimer = null;
    }
    if (playTimer !== null) {
      clearInterval(playTimer);
      playTimer = null;
    }
    if (wasm) {
      btnPlay.disabled = false;
      btnPause.disabled = true;
    }
  }

  function openCheckers() {
    if (!wasm || typeof wasm.app_click !== 'function') return;
    // Open Home menu (x: 0..44, y: 0..32) and click Checkers tile (slot 4).
    wasm.app_click(22, 16);
    wasm.app_click(76, 406);
  }

  function resetAppliance() {
    if (!wasm) return;
    stopLoops();
    ticks = 0;
    frames = 0;
    activeSeat = 0;
    scriptIndex = 0;
    selectedCell = null;
    wasm.app_init(800, 600);
    openCheckers();
    renderFrame();
    hintEl.textContent = 'Desktop reset. Click or type to interact.';
  }

  async function bootAppliance() {
    btnBoot.disabled = true;
    statusPill.textContent = 'BOOTING...';
    try {
      wasm = await loadWasm();
      wasm.app_init(800, 600);
      openCheckers();
      ticks = 0;
      frames = 0;
      activeSeat = 0;
      scriptIndex = 0;
      selectedCell = null;

      renderFrame();
      statusPill.textContent = 'ONLINE';
      statusPill.classList.add('ready');

      btnReset.disabled = false;
      btnStep.disabled = false;
      btnPlay.disabled = false;
      btnPause.disabled = true;
    } catch (err) {
      statusPill.textContent = 'ERROR';
      hintEl.textContent = `Boot failed: ${err.message}`;
      btnBoot.disabled = false;
    }
  }

  function canvasCoords(ev) {
    const rect = canvas.getBoundingClientRect();
    const x = Math.floor(((ev.clientX - rect.left) / rect.width) * canvas.width);
    const y = Math.floor(((ev.clientY - rect.top) / rect.height) * canvas.height);
    return [x, y];
  }

  canvas.addEventListener('click', (ev) => {
    if (!wasm) return;
    const [x, y] = canvasCoords(ev);
    if (typeof wasm.app_click === 'function') {
      wasm.app_click(x, y);
      renderFrame();
    }
  });

  canvas.addEventListener('mousemove', (ev) => {
    if (!wasm || typeof wasm.app_pointer_move !== 'function') return;
    const [x, y] = canvasCoords(ev);
    if (wasm.app_pointer_move(x, y)) {
      renderFrame();
    }
  });

  canvas.addEventListener('mouseleave', () => {
    if (!wasm || typeof wasm.app_pointer_leave !== 'function') return;
    if (wasm.app_pointer_leave()) {
      renderFrame();
    }
  });

  window.addEventListener('keydown', (ev) => {
    if (!wasm || typeof wasm.app_key_mods !== 'function') return;
    const mods = (ev.shiftKey ? 1 : 0) | (ev.ctrlKey ? 2 : 0) | (ev.altKey ? 4 : 0) | (ev.metaKey ? 8 : 0);
    if (wasm.app_key_mods(ev.keyCode, mods)) {
      ev.preventDefault();
      renderFrame();
    }
  });

  btnBoot.addEventListener('click', bootAppliance);
  btnReset.addEventListener('click', resetAppliance);
  btnStep.addEventListener('click', stepScenario);
  btnPlay.addEventListener('click', startLoops);
  btnPause.addEventListener('click', stopLoops);
})();
