<!DOCTYPE html><html lang="th">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>2D Puzzle Side Scroller Starter</title>
  <style>
    html, body {
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      overflow: hidden;
      background: #111827;
      font-family: Arial, sans-serif;
      color: #fff;
    }
    #game {
      display: block;
      width: 100vw;
      height: 100vh;
      background: linear-gradient(#0f172a, #1e293b);
    }
    .hud {
      position: fixed;
      left: 16px;
      top: 16px;
      background: rgba(0,0,0,0.45);
      padding: 12px 14px;
      border-radius: 12px;
      font-size: 14px;
      line-height: 1.5;
      user-select: none;
      max-width: 340px;
    }
    .hud b { color: #fbbf24; }
    .hint {
      position: fixed;
      right: 16px;
      top: 16px;
      background: rgba(15, 23, 42, 0.75);
      padding: 12px 14px;
      border-radius: 12px;
      font-size: 13px;
      line-height: 1.5;
      max-width: 320px;
      user-select: none;
    }
    .banner {
      position: fixed;
      left: 50%;
      top: 16px;
      transform: translateX(-50%);
      background: rgba(34, 197, 94, 0.18);
      border: 1px solid rgba(34, 197, 94, 0.45);
      color: #bbf7d0;
      padding: 10px 16px;
      border-radius: 999px;
      font-size: 14px;
      display: none;
      user-select: none;
    }
  </style>
</head>
<body>
  <canvas id="game"></canvas>  <div class="hud" id="hud"></div>
  <div class="hint">
    <b>Controls</b><br>
    A / ← : ซ้าย<br>
    D / → : ขวา<br>
    W / ↑ / Space : กระโดด / ปีนขึ้น<br>
    S / ↓ : ปีนลง<br>
    E : ดันกล่อง / เก็บกุญแจ / กดสวิตช์
  </div>
  <div class="banner" id="banner">ประตูเปิดแล้ว!</div><script>
(() => {
  const canvas = document.getElementById('game');
  const ctx = canvas.getContext('2d');
  const hud = document.getElementById('hud');
  const banner = document.getElementById('banner');

  const TILE = 32;
  const GRAVITY = 1800;
  const MOVE_SPEED = 260;
  const JUMP_SPEED = 650;
  const CLIMB_SPEED = 180;

  const input = {
    left: false,
    right: false,
    up: false,
    down: false,
    jumpPressed: false,
    interactPressed: false,
  };

  const keys = new Set();

  function resize() {
    canvas.width = innerWidth * devicePixelRatio;
    canvas.height = innerHeight * devicePixelRatio;
    canvas.style.width = innerWidth + 'px';
    canvas.style.height = innerHeight + 'px';
    ctx.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
  }
  addEventListener('resize', resize);
  resize();

  // Legend:
  // # wall, . empty, L ladder, S switch, K key, D door, B box, M moving platform, G goal, P start
  const map = [
    '####################################################################################################',
    '#..................................................................................................#',
    '#..................................................................................................#',
    '#.................................................................K................................#',
    '#.................#####............................................................................#',
    '#......................................................######......................................#',
    '#...........B.......................................................S..............................#',
    '#...........B.....................................L..................####..........................#',
    '#...........B.................................#####L...............................................#',
    '#...........B......................M.......................................................D.......#',
    '#...........B....................#####.....................................................###.....#',
    '#...........B........................................................................................#',
    '#..........P#........................................................................................#',
    '####################################################################################################',
  ];

  const world = {
    width: map[0].length,
    height: map.length,
    tiles: [],
    ladders: [],
    boxes: [],
    switches: [],
    keys: [],
    doors: [],
    movingPlatforms: [],
    goal: null,
    spawn: { x: 0, y: 0 },
  };

  for (let y = 0; y < map.length; y++) {
    world.tiles[y] = [];
    for (let x = 0; x < map[y].length; x++) {
      const c = map[y][x];
      world.tiles[y][x] = c;
      if (c === 'P') world.spawn = { x: x * TILE + 4, y: y * TILE - 8 };
      if (c === 'L') world.ladders.push({ x, y });
      if (c === 'B') world.boxes.push({ x: x * TILE, y: y * TILE });
      if (c === 'S') world.switches.push({ x: x * TILE, y: y * TILE, on: false });
      if (c === 'K') world.keys.push({ x: x * TILE + 8, y: y * TILE + 8, taken: false });
      if (c === 'D') world.doors.push({ x: x * TILE, y: y * TILE, open: false });
      if (c === 'M') world.movingPlatforms.push({ x: x * TILE, y: y * TILE, baseX: x * TILE, baseY: y * TILE, t: 0, w: 96, h: 16 });
      if (c === 'G') world.goal = { x: x * TILE, y: y * TILE };
    }
  }

  const player = {
    x: world.spawn.x,
    y: world.spawn.y,
    w: 22,
    h: 28,
    vx: 0,
    vy: 0,
    onGround: false,
    onLadder: false,
    carrying: false,
    keyCount: 0,
  };

  let cameraX = 0;
  let cameraY = 0;
  let hasWon = false;
  let lastTime = performance.now();
  let interactCooldown = 0;

  function setBanner(text, show = true) {
    banner.textContent = text;
    banner.style.display = show ? 'block' : 'none';
  }

  function rectsOverlap(a, b) {
    return a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y;
  }

  function isSolidTile(x, y) {
    if (y < 0 || y >= world.height || x < 0 || x >= world.width) return true;
    const c = world.tiles[y][x];
    return c === '#';
  }

  function isLadderAt(px, py, pw, ph) {
    for (const l of world.ladders) {
      const tileRect = { x: l.x * TILE, y: l.y * TILE, w: TILE, h: TILE };
      if (rectsOverlap({ x: px, y: py, w: pw, h: ph }, tileRect)) return true;
    }
    return false;
  }

  function getDoorOpen() {
    return world.switches.every(s => s.on) && player.keyCount >= 1;
  }

  function resolvePlayerAxis(dx, dy) {
    player.x += dx;
    let box = { x: player.x, y: player.y, w: player.w, h: player.h };
    for (let y = 0; y < world.height; y++) {
      for (let x = 0; x < world.width; x++) {
        if (world.tiles[y][x] === '#') {
          const tile = { x: x * TILE, y: y * TILE, w: TILE, h: TILE };
          if (rectsOverlap(box, tile)) {
            if (dx > 0) player.x = tile.x - player.w;
            if (dx < 0) player.x = tile.x + tile.w;
            box.x = player.x;
          }
        }
      }
    }

    player.y += dy;
    box = { x: player.x, y: player.y, w: player.w, h: player.h };
    player.onGround = false;
    for (let y = 0; y < world.height; y++) {
      for (let x = 0; x < world.width; x++) {
        if (world.tiles[y][x] === '#') {
          const tile = { x: x * TILE, y: y * TILE, w: TILE, h: TILE };
          if (rectsOverlap(box, tile)) {
            if (dy > 0) {
              player.y = tile.y - player.h;
              player.onGround = true;
              player.vy = 0;
            }
            if (dy < 0) {
              player.y = tile.y + tile.h;
              player.vy = 0;
            }
            box.y = player.y;
          }
        }
      }
    }
  }

  function nearObject(a, b, range = 20) {
    return Math.abs((a.x + a.w / 2) - (b.x + (b.w || TILE) / 2)) < range &&
           Math.abs((a.y + a.h / 2) - (b.y + (b.h || TILE) / 2)) < range;
  }

  function handleInteract() {
    if (interactCooldown > 0) return;
    interactCooldown = 0.2;

    // Key
    for (const k of world.keys) {
      if (!k.taken && rectsOverlap(player, { x: k.x, y: k.y, w: 16, h: 16 })) {
        k.taken = true;
        player.keyCount += 1;
        setBanner('เก็บกุญแจแล้ว');
        return;
      }
    }

    // Switch
    for (const s of world.switches) {
      if (nearObject(player, { x: s.x, y: s.y, w: TILE, h: TILE }, 28)) {
        s.on = true;
        setBanner('สวิตช์ทำงาน');
        return;
      }
    }

    // Push box when close and on ground
    for (const b of world.boxes) {
      const boxRect = { x: b.x, y: b.y, w: TILE, h: TILE };
      if (nearObject(player, boxRect, 30) && player.onGround) {
        if (keys.has('ArrowRight') || keys.has('KeyD')) b.x += TILE;
        if (keys.has('ArrowLeft') || keys.has('KeyA')) b.x -= TILE;
        setBanner('ดันกล่อง');
        return;
      }
    }
  }

  function updateBoxes(dt) {
    for (const b of world.boxes) {
      b.vy = (b.vy || 0) + GRAVITY * dt;
      b.y += b.vy * dt;

      const box = { x: b.x, y: b.y, w: TILE, h: TILE };
      let grounded = false;
      for (let y = 0; y < world.height; y++) {
        for (let x = 0; x < world.width; x++) {
          if (world.tiles[y][x] === '#') {
            const tile = { x: x * TILE, y: y * TILE, w: TILE, h: TILE };
            if (rectsOverlap(box, tile)) {
              if (b.vy > 0) {
                b.y = tile.y - TILE;
                b.vy = 0;
                grounded = true;
              }
            }
          }
        }
      }
      if (!grounded) b.vy = b.vy;
    }
  }

  function updateMovingPlatforms(dt) {
    for (const p of world.movingPlatforms) {
      p.t += dt;
      p.x = p.baseX + Math.sin(p.t * 1.2) * 120;
    }
  }

  function carryPlayerOnPlatform() {
    for (const p of world.movingPlatforms) {
      const plat = { x: p.x, y: p.y, w: p.w, h: p.h };
      const feet = { x: player.x, y: player.y + player.h, w: player.w, h: 4 };
      if (rectsOverlap(feet, plat) && player.vy >= 0) {
        player.y = p.y - player.h;
        player.onGround = true;
      }
    }
  }

  function updatePlayer(dt) {
    input.left = keys.has('ArrowLeft') || keys.has('KeyA');
    input.right = keys.has('ArrowRight') || keys.has('KeyD');
    input.up = keys.has('ArrowUp') || keys.has('KeyW') || keys.has('Space');
    input.down = keys.has('ArrowDown') || keys.has('KeyS');

    const climbing = isLadderAt(player.x, player.y, player.w, player.h);
    player.onLadder = climbing;

    if (climbing) {
      player.vy = 0;
      if (input.up) player.y -= CLIMB_SPEED * dt;
      if (input.down) player.y += CLIMB_SPEED * dt;
    } else {
      player.vy += GRAVITY * dt;
      if (input.jumpPressed && player.onGround) {
        player.vy = -JUMP_SPEED;
        player.onGround = false;
      }
    }

    player.vx = 0;
    if (input.left) player.vx = -MOVE_SPEED;
    if (input.right) player.vx = MOVE_SPEED;

    resolvePlayerAxis(player.vx * dt, 0);
    resolvePlayerAxis(0, player.vy * dt);

    carryPlayerOnPlatform();

    // Doors
    const open = getDoorOpen();
    for (const d of world.doors) d.open = open;

    // Door collision (closed doors are solid)
    for (const d of world.doors) {
      if (d.open) continue;
      const door = { x: d.x, y: d.y, w: TILE, h: TILE * 2 };
      if (rectsOverlap(player, door)) {
        if (player.vx > 0) player.x = door.x - player.w;
        if (player.vx < 0) player.x = door.x + door.w;
      }
    }

    // Win
    if (world.doors.length && world.doors[0].open) {
      const door = world.doors[0];
      const goalRect = { x: door.x + TILE + 8, y: door.y, w: TILE, h: TILE * 2 };
      if (rectsOverlap(player, goalRect)) {
        hasWon = true;
        setBanner('ชนะแล้ว!', true);
      }
    }

    // Stay inside map
    player.x = Math.max(0, Math.min(player.x, world.width * TILE - player.w));
    player.y = Math.max(0, Math.min(player.y, world.height * TILE - player.h));
  }

  function drawBackground() {
    const grad = ctx.createLinearGradient(0, 0, 0, innerHeight);
    grad.addColorStop(0, '#0f172a');
    grad.addColorStop(1, '#1e3a8a');
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, innerWidth, innerHeight);
  }

  function drawWorld() {
    const camX = cameraX;
    const camY = cameraY;

    for (let y = 0; y < world.height; y++) {
      for (let x = 0; x < world.width; x++) {
        const c = world.tiles[y][x];
        const sx = x * TILE - camX;
        const sy = y * TILE - camY;
        if (c === '#') {
          ctx.fillStyle = '#475569';
          ctx.fillRect(sx, sy, TILE, TILE);
          ctx.fillStyle = 'rgba(255,255,255,0.08)';
          ctx.fillRect(sx, sy, TILE, 4);
        }
      }
    }

    // Ladders
    ctx.fillStyle = '#f59e0b';
    for (const l of world.ladders) {
      const x = l.x * TILE - camX;
      const y = l.y * TILE - camY;
      ctx.fillRect(x + 12, y, 8, TILE);
      ctx.fillRect(x + 4, y + 8, 24, 4);
      ctx.fillRect(x + 4, y + 20, 24, 4);
    }

    // Boxes
    ctx.fillStyle = '#d97706';
    for (const b of world.boxes) {
      ctx.fillRect(b.x - camX, b.y - camY, TILE, TILE);
      ctx.strokeStyle = '#fcd34d';
      ctx.strokeRect(b.x - camX + 2, b.y - camY + 2, TILE - 4, TILE - 4);
    }

    // Switches
    for (const s of world.switches) {
      ctx.fillStyle = s.on ? '#22c55e' : '#ef4444';
      ctx.fillRect(s.x - camX + 6, s.y - camY + 18, 20, 8);
      ctx.fillStyle = '#1f2937';
      ctx.fillRect(s.x - camX + 11, s.y - camY + 8, 10, 14);
    }

    // Keys
    for (const k of world.keys) {
      if (k.taken) continue;
      ctx.fillStyle = '#facc15';
      ctx.beginPath();
      ctx.arc(k.x - camX + 8, k.y - camY + 8, 7, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillRect(k.x - camX + 11, k.y - camY + 7, 12, 3);
      ctx.fillRect(k.x - camX + 19, k.y - camY + 4, 3, 10);
    }

    // Doors
    for (const d of world.doors) {
      ctx.fillStyle = d.open ? '#10b981' : '#7c3aed';
      ctx.fillRect(d.x - camX, d.y - camY - TILE, TILE, TILE * 2);
      if (d.open) {
        ctx.fillStyle = 'rgba(255,255,255,0.25)';
        ctx.fillRect(d.x - camX + 10, d.y - camY - 8, 12, TILE * 2 - 16);
      } else {
        ctx.fillStyle = '#111827';
        ctx.fillRect(d.x - camX + 12, d.y - camY + 10, 8, 10);
      }
    }

    // Moving platforms
    ctx.fillStyle = '#38bdf8';
    for (const p of world.movingPlatforms) {
      ctx.fillRect(p.x - camX, p.y - camY, p.w, p.h);
    }

    // Player
    ctx.fillStyle = '#eab308';
    ctx.fillRect(player.x - camX, player.y - camY, player.w, player.h);
    ctx.fillStyle = '#111827';
    ctx.fillRect(player.x - camX + 5, player.y - camY + 7, 3, 3);
    ctx.fillRect(player.x - camX + 14, player.y - camY + 7, 3, 3);

    // Goal glow
    if (hasWon) {
      ctx.fillStyle = 'rgba(34,197,94,0.2)';
      ctx.fillRect(0, 0, innerWidth, innerHeight);
    }
  }

  function updateHUD() {
    hud.innerHTML = `
      <b>2D Puzzle Starter</b><br>
      Key: ${player.keyCount}<br>
      Switch: ${world.switches.filter(s => s.on).length}/${world.switches.length}<br>
      Door: ${getDoorOpen() ? 'Open' : 'Closed'}<br>
      ${hasWon ? '<b>Complete</b>' : 'Find key + activate switch + reach door'}
    `;
  }

  function loop(now) {
    const dt = Math.min(0.033, (now - lastTime) / 1000);
    lastTime = now;

    if (interactCooldown > 0) interactCooldown -= dt;

    updateMovingPlatforms(dt);
    updateBoxes(dt);
    updatePlayer(dt);

    // Camera follows player
    cameraX = Math.max(0, Math.min(player.x - innerWidth / 2, world.width * TILE - innerWidth));
    cameraY = Math.max(0, Math.min(player.y - innerHeight / 2, world.height * TILE - innerHeight));

    drawBackground();
    drawWorld();
    updateHUD();

    requestAnimationFrame(loop);
  }

  addEventListener('keydown', (e) => {
    keys.add(e.code);
    if (e.code === 'KeyE') handleInteract();
    if (e.code === 'Space' || e.code === 'KeyW' || e.code === 'ArrowUp') input.jumpPressed = true;
    if (e.code === 'KeyE') input.interactPressed = true;
    if ([ 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Space' ].includes(e.code)) e.preventDefault();
  });

  addEventListener('keyup', (e) => {
    keys.delete(e.code);
    if (e.code === 'Space' || e.code === 'KeyW' || e.code === 'ArrowUp') input.jumpPressed = false;
    if (e.code === 'KeyE') input.interactPressed = false;
  });

  // Safety: place player on top of ground if spawn is inside wall
  player.y = Math.min(player.y, 300);

  setBanner('เก็บกุญแจ + เปิดสวิตช์ + ไปประตู', true);
  setTimeout(() => setBanner('', false), 2200);

  requestAnimationFrame(loop);
})();
</script></body>
</html>
