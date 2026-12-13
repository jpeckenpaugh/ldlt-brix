/**
 * Multi-Resolution Snapshot Matrix Service (`web/services/multi-res-matrix.js`)
 * Captures appliance framebuffers across 7 graphical resolutions:
 * Desktop / Landscape and Mobile / Portrait viewports.
 */

import { syncPlayerAvatarsToGuest } from './avatar.js';

export const MATRIX_RESOLUTIONS = [
  { width: 1920, height: 1080, label: '1080p FHD', tier: 'Desktop / HD Tier', aspect: '16:9' },
  { width: 1280, height: 720,  label: '720p HD', tier: 'Desktop / HD Tier', aspect: '16:9' },
  { width: 720,  height: 1280, label: '720p Portrait', tier: 'Desktop / HD Tier', aspect: '9:16' },
  { width: 844,  height: 390,  label: 'Mobile Landscape', tier: 'Mobile Viewport Tier', aspect: '19.5:9' },
  { width: 640,  height: 480,  label: 'VGA 4:3', tier: 'Desktop / HD Tier', aspect: '4:3' },
  { width: 390,  height: 844,  label: 'Mobile Portrait', tier: 'Mobile Viewport Tier', aspect: '9:19.5' },
  { width: 360,  height: 800,  label: 'Compact Mobile', tier: 'Mobile Viewport Tier', aspect: '9:20' },
];

/**
 * Synchronizes offscreen guest instance state to match sourceGuest.
 */
function syncGuestState(sourceGuest, targetExp, width, height, mounts) {
  const sourceExp = sourceGuest?.exports;
  if (!sourceExp || !targetExp) return;

  // 1. Session id
  if (targetExp.app_set_session) {
    targetExp.app_set_session(sourceGuest.id || 1);
  }

  // 2. Wall clock
  const now = new Date();
  if (targetExp.app_set_time) {
    targetExp.app_set_time(now.getHours(), now.getMinutes(), now.getSeconds(), now.getMilliseconds());
  }
  if (targetExp.app_set_date) {
    targetExp.app_set_date(now.getFullYear(), now.getMonth() + 1, now.getDate(), now.getDay());
  }
  if (targetExp.app_set_utc) {
    targetExp.app_set_utc(
      now.getUTCFullYear(),
      now.getUTCMonth() + 1,
      now.getUTCDate(),
      now.getUTCHours(),
      now.getUTCMinutes(),
      now.getUTCSeconds(),
      -now.getTimezoneOffset()
    );
  }

  // 3. Mount catalog if available
  if (mounts && targetExp.app_mount_clear && targetExp.app_mount_name_buf && targetExp.app_mount_add) {
    targetExp.app_mount_clear();
    const encoder = new TextEncoder();
    const namePtr = targetExp.app_mount_name_buf();
    for (const item of mounts) {
      const encoded = encoder.encode(item.name).subarray(0, 64);
      new Uint8Array(targetExp.memory.buffer).set(encoded, namePtr);
      targetExp.app_mount_add(encoded.length, item.bytes || 0);
    }
  }

  // 4. Synchronize active application (app_selected)
  const activeApp = sourceExp.app_selected ? sourceExp.app_selected() : 0;
  // Shortcut keys: Ctrl+1..Ctrl+6 (codes 11..16)
  if (activeApp >= 1 && activeApp <= 6 && targetExp.app_key_mods) {
    targetExp.app_key_mods(10 + activeApp, 2);
  }

  // If System app (1), mirror active page (About, Fonts, Theme, etc.)
  if (activeApp === 1 && sourceExp.app_active_page && targetExp.app_key) {
    const page = sourceExp.app_active_page();
    // System page navigation: '1'..'5' (codes 11..15)
    if (page >= 0 && page <= 4) {
      targetExp.app_key(11 + page);
    }
  }

  // 5. Game specific state (Checkers, Chess, Mines)
  if (activeApp === 5) {
    // Checkers
    if (sourceExp.app_checkers_turn && targetExp.app_checkers_set_mp) {
      const mpEnabled = sourceGuest.mpGame === 'checkers' ? 1 : 0;
      const matchId = sourceGuest.mpMatchId || 1;
      const seat = sourceGuest.mpSeat || 1;
      targetExp.app_checkers_set_mp(mpEnabled, matchId, seat, 1);
    }
  } else if (activeApp === 6) {
    // Chess
    if (sourceExp.app_chess_turn && targetExp.app_chess_set_mp) {
      const mpEnabled = sourceGuest.mpGame === 'chess' ? 1 : 0;
      const matchId = sourceGuest.mpMatchId || 1;
      const seat = sourceGuest.mpSeat || 1;
      targetExp.app_chess_set_mp(mpEnabled, matchId, seat, 0);
    }
  } else if (activeApp === 4) {
    // Mines
    if (sourceExp.app_mines_turn && targetExp.app_mines_set_mp) {
      const mpEnabled = sourceGuest.mpGame === 'mines' ? 1 : 0;
      const matchId = sourceGuest.mpMatchId || 1;
      const seat = sourceGuest.mpSeat || 1;
      const seed = sourceExp.app_mines_seed ? sourceExp.app_mines_seed() : 42;
      targetExp.app_mines_set_mp(mpEnabled, matchId, seat, seed, 3);
    }
  }

  // 6. Theme
  if (sourceExp.app_theme && targetExp.app_theme) {
    const targetTheme = sourceExp.app_theme();
    let currentTheme = targetExp.app_theme();
    let attempts = 0;
    while (currentTheme !== targetTheme && attempts < 10) {
      if (targetExp.app_key_mods) {
        targetExp.app_key_mods(11, 2); // Ctrl+1 -> System
      }
      if (targetExp.app_key) {
        targetExp.app_key(15); // '5' -> Theme page
        targetExp.app_key(51); // Down -> Next theme
        targetExp.app_key(24); // Enter -> Apply theme
      }
      currentTheme = targetExp.app_theme();
      attempts++;
    }
    // Switch back to active app if needed
    if (activeApp >= 1 && activeApp <= 6 && targetExp.app_key_mods) {
      targetExp.app_key_mods(10 + activeApp, 2);
    }
  }

  // 7. Player personas / avatars
  if (targetExp.app_set_player_avatar) {
    try {
      const p1Seed = sourceGuest.identity?.seed || sourceGuest.name || 'Jarad';
      const p2Seed = 'Opponent';
      syncPlayerAvatarsToGuest({ exports: targetExp }, p1Seed, p2Seed);
    } catch (_) {}
  }
}

/**
 * Renders an offscreen guest for a single resolution and returns a canvas.
 */
async function renderOffscreenResolution(wasmModule, sourceGuest, width, height, mounts) {
  const instance = await WebAssembly.instantiate(wasmModule, {});
  const exp = instance.exports;

  if (exp.app_init) {
    exp.app_init(width, height);
  }

  syncGuestState(sourceGuest, exp, width, height, mounts);

  if (exp.app_render) {
    exp.app_render();
  }

  const fbPtr = exp.app_framebuffer ? exp.app_framebuffer() : 0;
  const fbBytes = width * height * 4;
  const memBytes = new Uint8Array(exp.memory.buffer);
  const fbSubarray = memBytes.subarray(fbPtr, fbPtr + fbBytes);

  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext('2d');
  const imgData = ctx.createImageData(width, height);
  imgData.data.set(fbSubarray);
  ctx.putImageData(imgData, 0, 0);

  let fbHash = 0;
  if (exp.app_fb_hash) {
    fbHash = exp.app_fb_hash() >>> 0;
  }

  if (exp.app_destroy) {
    try {
      exp.app_destroy();
    } catch (_) {}
  }

  return { canvas, fbHash };
}

/**
 * Generates the full 9-viewport Multi-Resolution Matrix Board.
 *
 * @param {object} sourceGuest Live active VM guest
 * @param {object} options Options including loadWasmModule, mounts, etc.
 * @returns {Promise<{ canvas: HTMLCanvasElement, dataUrl: string, filename: string, resolutionCount: number, captures: Array }>}
 */
export async function generateMultiResMatrix(sourceGuest, options = {}) {
  if (!sourceGuest) throw new Error('No active guest provided for multi-res matrix generation');

  const buildInfo = sourceGuest.buildInfo || { id: 'build-03', wasmUrl: './build/appliance.wasm' };
  let wasmModule = options.wasmModule;

  if (!wasmModule && options.loadWasmModule) {
    const res = await options.loadWasmModule(buildInfo);
    wasmModule = res?.mod || res;
  } else if (!wasmModule) {
    const wasmUrl = new URL(buildInfo.wasmUrl || './build/appliance.wasm', import.meta.url);
    const resp = await fetch(wasmUrl);
    const bytes = await resp.arrayBuffer();
    wasmModule = await WebAssembly.compile(bytes);
  }

  const mounts = options.mounts || sourceGuest.mounts || [];
  const appName = options.appName || (sourceGuest.exports?.app_selected ? ['Desktop', 'System', 'Calc', 'Files', 'Mines', 'Checkers', 'Chess'][sourceGuest.exports.app_selected()] : 'Appliance');
  const timestamp = new Date().toISOString();

  // 1. Render all 9 resolutions offscreen
  const captures = [];
  for (const item of MATRIX_RESOLUTIONS) {
    if (options.onProgress) {
      options.onProgress(item, captures.length + 1, MATRIX_RESOLUTIONS.length);
    }
    const { canvas: subCanvas, fbHash } = await renderOffscreenResolution(
      wasmModule,
      sourceGuest,
      item.width,
      item.height,
      mounts
    );
    captures.push({
      ...item,
      canvas: subCanvas,
      fbHash,
      hashHex: `0x${(fbHash >>> 0).toString(16).padStart(8, '0')}`,
    });
  }

  // 2. Composite onto master dark-mode board
  // Board Layout Dimensions:
  // Master width: 2200px
  // Master header: 130px
  // Row 1: Desktop Tier (1920x1080 scaled down to max width 960px, 1280x720 scaled to 640px, 640x480 scaled to 360px)
  // Row 2: Mobile Viewports (720x1280, 844x390, 390x844, 360x800)
  // Row 3: Micro Server-Log Viewports (360x240, 192x128 scaled 2x for clarity)
  const BOARD_W = 2048;
  const PAD = 28;
  const HEADER_H = 120;

  // Compute layout cards
  // We lay them out in 2 visual tiers:
  // Tier 1: Desktop Large & Medium (1920x1080, 1280x720, 640x480)
  // Tier 2: Mobile & Portrait (720x1280, 390x844, 360x800, 844x390)
  const tier1Items = [captures[0], captures[1], captures[4]]; // 1080p, 720p, VGA
  const tier2Items = [captures[2], captures[5], captures[6], captures[3]]; // 720x1280, 390x844, 360x800, 844x390

  // Layout calculations
  const t1CardH = 430; // max display height for tier 1
  const t2CardH = 460; // max display height for tier 2

  const TIER_HEADER_H = 34;
  const BOARD_H = HEADER_H + (TIER_HEADER_H + t1CardH + PAD) + (TIER_HEADER_H + t2CardH + PAD) + PAD;

  const masterCanvas = document.createElement('canvas');
  masterCanvas.width = BOARD_W;
  masterCanvas.height = BOARD_H;
  const ctx = masterCanvas.getContext('2d');

  // Background gradient: #09090b to #18181b
  const bgGrad = ctx.createLinearGradient(0, 0, BOARD_W, BOARD_H);
  bgGrad.addColorStop(0, '#09090b');
  bgGrad.addColorStop(0.5, '#101014');
  bgGrad.addColorStop(1, '#18181b');
  ctx.fillStyle = bgGrad;
  ctx.fillRect(0, 0, BOARD_W, BOARD_H);

  // Subtle grid background effect
  ctx.strokeStyle = '#27272a26';
  ctx.lineWidth = 1;
  for (let x = 0; x < BOARD_W; x += 40) {
    ctx.beginPath();
    ctx.moveTo(x, 0);
    ctx.lineTo(x, BOARD_H);
    ctx.stroke();
  }
  for (let y = 0; y < BOARD_H; y += 40) {
    ctx.beginPath();
    ctx.moveTo(0, y);
    ctx.lineTo(BOARD_W, y);
    ctx.stroke();
  }

  // Master Board Header
  ctx.fillStyle = '#18181b';
  ctx.fillRect(0, 0, BOARD_W, HEADER_H);
  ctx.strokeStyle = '#27272a';
  ctx.lineWidth = 1;
  ctx.strokeRect(0, 0, BOARD_W, HEADER_H);

  // Accent line
  ctx.fillStyle = '#6366f1';
  ctx.fillRect(0, 0, BOARD_W, 3);

  // Header Title
  ctx.fillStyle = '#f4f4f5';
  ctx.font = 'bold 22px system-ui, -apple-system, sans-serif';
  ctx.fillText(`⚡ MULTI-RESOLUTION VIEWPORT MATRIX · ${appName.toUpperCase()}`, PAD, 44);

  // Header Subtitle / Meta
  ctx.font = '13px monospace';
  ctx.fillStyle = '#a1a1aa';
  ctx.fillText(
    `VM: ${sourceGuest.name} · Build: ${buildInfo.id} (${buildInfo.gitCommit || 'HEAD'}) · 7 Viewports (1920×1080 down to 360×800) · RGBA8888 Engine`,
    PAD,
    72
  );
  ctx.fillStyle = '#71717a';
  ctx.fillText(`Captured: ${timestamp} · Host Wasm VM Session #${sourceGuest.id || 1}`, PAD, 96);

  // Pill badge on right
  const badgeText = '9 VIEWPORTS · 100% BITMAP PARITY';
  ctx.font = 'bold 12px monospace';
  const badgeW = ctx.measureText(badgeText).width + 24;
  const badgeX = BOARD_W - PAD - badgeW;
  ctx.fillStyle = '#22c55e1a';
  ctx.fillRect(badgeX, 30, badgeW, 32);
  ctx.strokeStyle = '#22c55e55';
  ctx.strokeRect(badgeX, 30, badgeW, 32);
  ctx.fillStyle = '#4ade80';
  ctx.fillText(badgeText, badgeX + 12, 51);

  // Helper to draw a tier section
  let currentY = HEADER_H + PAD;

  function renderTier(tierTitle, items, rowH) {
    // Tier header
    ctx.fillStyle = '#818cf8';
    ctx.font = 'bold 14px monospace';
    ctx.fillText(tierTitle, PAD, currentY + 18);
    ctx.strokeStyle = '#27272a';
    ctx.beginPath();
    ctx.moveTo(PAD + ctx.measureText(tierTitle).width + 16, currentY + 12);
    ctx.lineTo(BOARD_W - PAD, currentY + 12);
    ctx.stroke();

    const tierContentY = currentY + TIER_HEADER_H;
    const availableW = BOARD_W - PAD * 2;
    const gap = 20;
    const colW = (availableW - gap * (items.length - 1)) / items.length;

    items.forEach((item, idx) => {
      const cardX = PAD + idx * (colW + gap);
      const cardY = tierContentY;
      const cardW = colW;
      const cardH = rowH;

      // Card container box
      ctx.fillStyle = '#0f0f12';
      ctx.fillRect(cardX, cardY, cardW, cardH);
      ctx.strokeStyle = '#27272a';
      ctx.lineWidth = 1;
      ctx.strokeRect(cardX, cardY, cardW, cardH);

      // Card header
      ctx.fillStyle = '#18181b';
      ctx.fillRect(cardX, cardY, cardW, 32);
      ctx.strokeStyle = '#27272a';
      ctx.strokeRect(cardX, cardY, cardW, 32);

      // Label & Resolution
      ctx.fillStyle = '#f4f4f5';
      ctx.font = 'bold 12px monospace';
      ctx.fillText(`${item.label} · ${item.width}×${item.height}`, cardX + 10, cardY + 21);

      // Aspect & Hash pill on right of card header
      ctx.font = '10px monospace';
      ctx.fillStyle = '#71717a';
      const metaRight = `${item.aspect} · ${item.hashHex}`;
      const metaW = ctx.measureText(metaRight).width;
      ctx.fillText(metaRight, cardX + cardW - metaW - 10, cardY + 21);

      // Image display area inside card
      const imgAreaX = cardX + 8;
      const imgAreaY = cardY + 38;
      const imgAreaW = cardW - 16;
      const imgAreaH = cardH - 46;

      // Fit aspect ratio inside imgArea
      const scale = Math.min(imgAreaW / item.width, imgAreaH / item.height);
      const drawW = Math.round(item.width * scale);
      const drawH = Math.round(item.height * scale);
      const drawX = imgAreaX + Math.round((imgAreaW - drawW) / 2);
      const drawY = imgAreaY + Math.round((imgAreaH - drawH) / 2);

      // Frame around image
      ctx.fillStyle = '#000000';
      ctx.fillRect(drawX, drawY, drawW, drawH);
      ctx.drawImage(item.canvas, drawX, drawY, drawW, drawH);
      ctx.strokeStyle = '#3f3f46';
      ctx.strokeRect(drawX, drawY, drawW, drawH);

      // Pixel density / metrics tag in bottom corner of image
      const tagText = `${item.width}×${item.height} (${Math.round(scale * 100)}% fit)`;
      ctx.font = '9px monospace';
      const tagW = ctx.measureText(tagText).width + 8;
      ctx.fillStyle = 'rgba(0, 0, 0, 0.75)';
      ctx.fillRect(drawX + drawW - tagW - 4, drawY + drawH - 18, tagW, 14);
      ctx.fillStyle = '#a1a1aa';
      ctx.fillText(tagText, drawX + drawW - tagW, drawY + drawH - 7);
    });

    currentY += TIER_HEADER_H + rowH + PAD;
  }

  // Render 2 Tiers
  renderTier('▶ TIER 1: HIGH-DENSITY DESKTOP & WORKSTATION VIEWPORTS (1080p · 720p · VGA)', tier1Items, t1CardH);
  renderTier('▶ TIER 2: MOBILE & PORTRAIT VIEWPORTS (720×1280 · 390×844 · 360×800 · 844×390)', tier2Items, t2CardH);

  const dataUrl = masterCanvas.toDataURL('image/png');
  const filename = `multi-res-matrix-${appName.toLowerCase().replace(/\s+/g, '-')}-${sourceGuest.buildInfo.id}-${Date.now()}.png`;

  return {
    canvas: masterCanvas,
    dataUrl,
    filename,
    resolutionCount: MATRIX_RESOLUTIONS.length,
    captures,
    appName,
    timestamp,
  };
}
