<!DOCTYPE html><html lang="th">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>2D Puzzle Side Scroller — v2 (Level Design + Particles)</title>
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
      max-width: 360px;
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
    .hint b { color: #93c5fd; }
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
      transition: opacity 0.2s;
    }
    .zoneBanner {
      position: fixed;
      left: 50%;
      bottom: 28px;
      transform: translateX(-50%);
      background: rgba(59, 130, 246, 0.18);
      border: 1px solid rgba(59, 130, 246, 0.45);
      color: #dbeafe;
      padding: 8px 18px;
      border-radius: 999px;
      font-size: 13px;
      display: none;
      user-select: none;
    }
  </style>
</head>
<body>
  <canvas id="game"></canvas>
  <div class="hud" id="hud"></div>
  <div class="hint">
    <b>Controls</b><br>
    A / ← : ซ้าย<br>
    D / → : ขวา<br>
    W / ↑ / Space : กระโดด / ปีนขึ้น<br>
    S / ↓ : ปีนลง<br>
    E : ดันกล่อง / เก็บกุญแจ / กดสวิตช์
  </div>
  <div class="banner" id="banner"></div>
  <div class="zoneBanner" id="zoneBanner"></div>

<script>
/* =====================================================================
   2D PUZZLE SIDE-SCROLLER — v2

   สรุปการแก้ไขจากต้นฉบับ:
   1) Collision ใหม่: ใช้ "solid grid" (boolean 2D array) + broad-phase
      (คำนวณเฉพาะ tile ที่ทับกับ hitbox จริง ๆ) แทนการสแกนทั้งแมพทุกเฟรม
      -> เร็วขึ้นมาก เมื่อแมพมีขนาดใหญ่
   2) Particle system แบบเบา ๆ: ฝุ่นตอนเดิน/กระโดด/ลงพื้น, ประกายตอนเก็บ
      กุญแจ, แสงตอนกดสวิตช์, ผงคอนเฟตติตอนชนะ
   3) Animation: เดินแบบขาสวิง, squash/stretch ตอนกระโดด-ลงพื้น,
      ประตูเลื่อนเปิดแบบ lerp, สวิตช์มีอนิเมชันกดลง
   4) ออกแบบฉากใหม่ทั้งหมดแบบ "level builder" (เขียนเป็นโค้ดแทน ASCII art)
      มี Legend / Critical Path อธิบายไว้ด้านล่าง และมี zone banner
      บอกผู้เล่นว่ากำลังอยู่ส่วนไหนของฉาก
   ===================================================================== */

(() => {
  const canvas = document.getElementById('game');
  const ctx = canvas.getContext('2d');
  const hud = document.getElementById('hud');
  const banner = document.getElementById('banner');
  const zoneBannerEl = document.getElementById('zoneBanner');

  const TILE = 32;
  const GRAVITY = 1800;
  const MOVE_SPEED = 260;
  const JUMP_SPEED = 650;
  const CLIMB_SPEED = 180;

  // ------------------------------------------------------------------
  // LEGEND (สัญลักษณ์ของฉาก)
  // ------------------------------------------------------------------
  // #  : กำแพง/พื้นทึบ (solid grid, ไม่ใช่ ASCII แล้ว แต่ความหมายเดิม)
  // L  : บันได (ปีนขึ้น/ลงได้)
  // B  : กล่องดันได้ (มีแรงโน้มถ่วง ตกหาพื้นเอง)
  // S  : สวิตช์ (ต้องกด "E" ใกล้ ๆ — ฉากนี้มี 2 ตัว ต้องกดให้ครบ)
  // K  : กุญแจ (เก็บด้วย "E")
  // D  : ประตู (เปิดเมื่อ: มีกุญแจ >=1 ชิ้น และสวิตช์ครบทุกตัว)
  // M  : แพลตฟอร์มเคลื่อนที่ (แนวนอน/แนวตั้ง แล้วแต่ฉาก)
  // G  : จุดชนะ (Goal) — เดินเข้าไปหลังประตูเปิดแล้วเพื่อชนะ
  // P  : จุดเริ่ม (Spawn)
  // ------------------------------------------------------------------
  // CRITICAL PATH (เส้นทางหลักจากต้นจนจบ)
  // ------------------------------------------------------------------
  // Zone 0  จุดเริ่มต้น        : ฝึกเดิน + กระโดดข้ามบล็อกเตี้ย ๆ
  // Zone 1  สะพานกล่อง         : ดันกล่อง 3 ใบลงหลุมให้เรียงเป็นสะพาน
  //                              เพื่อเดินข้ามหุบเหวแรก
  // Zone 2  หอคอยกุญแจ         : ปีนบันไดยาวขึ้นไปบนสุดเพื่อเก็บกุญแจ
  //                              แล้วกระโดดลงมาทางเดินด้านล่าง
  // Zone 3  ทางเดินกลับสู่พื้น  : เดินตามทางเดิน แล้วปีนบันไดลงสู่พื้นหลัก
  // Zone 4  หุบเหวแพลตฟอร์ม    : ใช้แพลตฟอร์มเคลื่อนที่แนวนอนข้ามหุบเหวกว้าง
  // Zone 5  ลิฟต์สวิตช์ที่สอง  : ขึ้นแพลตฟอร์มเคลื่อนที่แนวตั้ง (ลิฟต์)
  //                              ไปกดสวิตช์ตัวที่สองบนที่สูง
  // Zone 6  ประตูสุดท้าย       : เมื่อมีกุญแจ + สวิตช์ครบ 2/2 ประตูจะเปิด
  //                              เดินผ่านไปยังจุด Goal เพื่อชนะ
  // ------------------------------------------------------------------

  const WORLD_W = 110;
  const WORLD_H = 18;

  const world = {
    width: WORLD_W,
    height: WORLD_H,
    solid: Array.from({ length: WORLD_H }, () => new Array(WORLD_W).fill(false)),
    ladderSet: new Set(),
    boxes: [],
    switches: [],
    keys: [],
    doors: [],
    movingPlatforms: [],
    goal: null,
    spawn: { x: 0, y: 0 },
  };

  // ---- Level builder helpers ----------------------------------------
  function setSolid(x, y, val = true) {
    if (x >= 0 && x < world.width && y >= 0 && y < world.height) world.solid[y][x] = val;
  }
  function wallRow(x1, x2, y) { for (let x = x1; x <= x2; x++) setSolid(x, y, true); }
  function wallCol(y1, y2, x) { for (let y = y1; y <= y2; y++) setSolid(x, y, true); }
  function wallRect(x1, y1, x2, y2) { for (let y = y1; y <= y2; y++) wallRow(x1, x2, y); }
  function addLadder(x, y1, y2) { for (let y = y1; y <= y2; y++) world.ladderSet.add(x + ',' + y); }
  function addBox(tx, ty) { world.boxes.push({ x: tx * TILE, y: ty * TILE, w: TILE, h: TILE, vy: 0, squash: 0 }); }
  function addSwitch(tx, ty) { world.switches.push({ x: tx * TILE, y: ty * TILE, on: false, anim: 0 }); }
  function addKey(tx, ty) { world.keys.push({ x: tx * TILE + 8, y: ty * TILE + 8, taken: false, bob: Math.random() * 10 }); }
  function addDoor(tx, ty) {
    // ty = แถวที่ฐานประตูแปะพื้น, ตัวประตูสูง 2 ช่อง (ty-1 และ ty)
    world.doors.push({ x: tx * TILE, y: (ty - 1) * TILE, w: TILE, h: TILE * 2, open: false, anim: 0 });
  }
  function addMovingPlatform(tx, ty, opts = {}) {
    const p = {
      baseX: tx * TILE, baseY: ty * TILE,
      x: tx * TILE, y: ty * TILE,
      w: opts.w || 96, h: opts.h || 16,
      amp: opts.amp || 120, speed: opts.speed || 1.0,
      axis: opts.axis || 'x', t: opts.phase || 0,
      dx: 0, dy: 0,
    };
    world.movingPlatforms.push(p);
    return p;
  }
  function setGoal(tx, ty) { world.goal = { x: tx * TILE, y: ty * TILE, w: TILE, h: TILE }; }
  function setSpawn(tx, ty) { world.spawn = { x: tx * TILE + 4, y: ty * TILE - 8 }; }

  function buildLevel() {
    // กรอบนอกของแมพ (เพดาน, พื้นฐานกันตก, กำแพงซ้าย-ขวา)
    wallRow(0, WORLD_W - 1, 0);
    wallRow(0, WORLD_W - 1, WORLD_H - 1);
    wallCol(0, WORLD_H - 1, 0);
    wallCol(0, WORLD_H - 1, WORLD_W - 1);

    // ===== Zone 0: จุดเริ่มต้น (x:1-16) =====================
    wallRow(1, 16, 14);
    setSolid(10, 13, true); // บล็อกเตี้ย ๆ ให้ฝึกกระโดด
    setSpawn(3, 13);

    // ===== Zone 1: สะพานกล่องข้ามหุบเหว (x:17-30) ===========
    // ไม่มีพื้นช่วง 17-30 ที่แถว 14 -> เป็นหลุม ผู้เล่นต้องดันกล่อง
    // 3 ใบลงไปเรียงเป็นสะพานบนพื้นฐาน (แถว 16) แล้วเดินข้าม
    addBox(14, 11);
    addBox(15, 11);
    addBox(16, 11);
    addLadder(31, 4, 17); // บันไดยาวฝั่งขวาของหุบเหว (ใช้ต่อกับ Zone 2 ด้วย)

    // ===== Zone 2: หอคอยกุญแจ (x:28-40, ปีนขึ้นสูง) ==========
    wallRow(28, 38, 4); // ที่ยืนบนสุด
    addKey(33, 3);
    wallRow(28, 50, 8); // ทางเดินกลาง (รับตอนกระโดด/เดินลงจากหอคอย)
    addLadder(50, 8, 14); // บันไดลงจากทางเดินกลางสู่พื้นหลัก

    // ===== Zone 3: ทางเดินกลับสู่พื้นหลัก (x:50-58) ==========
    wallRow(50, 58, 14);

    // ===== Zone 4: หุบเหวแพลตฟอร์มเคลื่อนที่ (x:59-83) =======
    wallRow(84, 92, 14);
    addMovingPlatform(70, 14, { axis: 'x', amp: 190, speed: 0.8, w: 96, h: 16, phase: 0 });
    addSwitch(86, 14); // สวิตช์ตัวแรก ฝั่งหลังหุบเหว

    // ===== Zone 5: ลิฟต์ไปสวิตช์ที่สอง (x:84-96, แนวตั้ง) =====
    wallRow(90, 100, 5); // ที่ยืนบนสุดของลิฟต์
    addMovingPlatform(91, 12, { axis: 'y', amp: 130, speed: 0.9, w: 80, h: 16, phase: 1.6 });
    addSwitch(94, 5); // สวิตช์ตัวที่สอง บนที่สูง

    // ===== Zone 6: ประตูสุดท้าย + จุดชนะ (x:98-108) ==========
    wallRow(98, 108, 14);
    addDoor(103, 14);
    setGoal(106, 14);
  }

  buildLevel();

  // เก็บลำดับโซนไว้ทำ banner บอกตำแหน่งผู้เล่น (สอดคล้องกับ Critical Path ด้านบน)
  const ZONES = [
    { x: 0, label: 'Zone 0 — จุดเริ่มต้น: ฝึกเดิน + กระโดด' },
    { x: 17, label: 'Zone 1 — ดันกล่องลงหลุม ทำสะพานข้ามหุบเหว' },
    { x: 28, label: 'Zone 2 — ปีนบันไดขึ้นหอคอย เก็บกุญแจ' },
    { x: 50, label: 'Zone 3 — เดินกลับสู่พื้นหลัก' },
    { x: 59, label: 'Zone 4 — ใช้แพลตฟอร์มเคลื่อนที่ข้ามหุบเหว' },
    { x: 84, label: 'Zone 5 — ขึ้นลิฟต์ไปกดสวิตช์ที่สอง' },
    { x: 98, label: 'Zone 6 — ประตูสุดท้าย: ต้องมีกุญแจ + สวิตช์ครบ 2/2' },
  ];
  let currentZoneIdx = -1;

  // ------------------------------------------------------------------
  // PARTICLES
  // ------------------------------------------------------------------
  const particles = [];
  function spawnParticles(x, y, count, opts = {}) {
    const {
      color = '#fff', spread = 80, speed = 120, gravityScale = 1,
      life = 0.5, sizeMin = 2, sizeMax = 4, upBias = 0,
    } = opts;
    for (let i = 0; i < count; i++) {
      const ang = Math.random() * Math.PI * 2;
      const sp = (Math.random() * 0.6 + 0.4) * speed;
      particles.push({
        x, y,
        vx: Math.cos(ang) * sp * (spread / 100),
        vy: Math.sin(ang) * sp * (spread / 100) - upBias,
        life, maxLife: life,
        size: sizeMin + Math.random() * (sizeMax - sizeMin),
        color, gravityScale,
      });
    }
  }
  function updateParticles(dt) {
    for (let i = particles.length - 1; i >= 0; i--) {
      const p = particles[i];
      p.vy += GRAVITY * p.gravityScale * dt;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.life -= dt;
      if (p.life <= 0) particles.splice(i, 1);
    }
  }
  function drawParticles(camX, camY) {
    for (const p of particles) {
      const a = Math.max(0, p.life / p.maxLife);
      ctx.globalAlpha = a;
      ctx.fillStyle = p.color;
      ctx.beginPath();
      ctx.arc(p.x - camX, p.y - camY, p.size * a + p.size * 0.3, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.globalAlpha = 1;
  }

  // ------------------------------------------------------------------
  // COLLISION (refactored: solid-grid + broad-phase)
  // ------------------------------------------------------------------
  function isSolidTile(tx, ty) {
    if (tx < 0 || tx >= world.width || ty < 0 || ty >= world.height) return true;
    return world.solid[ty][tx];
  }
  function rectsOverlap(a, b) {
    return a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y;
  }
  function tileRangeFor(rect) {
    return {
      x0: Math.max(0, Math.floor(rect.x / TILE)),
      x1: Math.min(world.width - 1, Math.floor((rect.x + rect.w) / TILE)),
      y0: Math.max(0, Math.floor(rect.y / TILE)),
      y1: Math.min(world.height - 1, Math.floor((rect.y + rect.h) / TILE)),
    };
  }

  // เคลื่อนที่ entity ตามแกนทีละแกน แล้ว resolve เฉพาะ tile ที่ใกล้ hitbox
  // จริง ๆ (ไม่สแกนทั้งแมพ) — คืนค่า flags ว่าชนด้านไหนบ้าง
  function moveAndCollide(entity, dx, dy) {
    const result = { hitGround: false, hitCeiling: false, hitSide: false };

    if (dx !== 0) {
      entity.x += dx;
      const rect = { x: entity.x, y: entity.y, w: entity.w, h: entity.h };
      const { x0, x1, y0, y1 } = tileRangeFor(rect);
      for (let ty = y0; ty <= y1; ty++) {
        for (let tx = x0; tx <= x1; tx++) {
          if (!isSolidTile(tx, ty)) continue;
          const tile = { x: tx * TILE, y: ty * TILE, w: TILE, h: TILE };
          if (rectsOverlap(rect, tile)) {
            if (dx > 0) entity.x = tile.x - entity.w;
            else entity.x = tile.x + TILE;
            rect.x = entity.x;
            result.hitSide = true;
          }
        }
      }
    }

    if (dy !== 0) {
      entity.y += dy;
      const rect = { x: entity.x, y: entity.y, w: entity.w, h: entity.h };
      const { x0, x1, y0, y1 } = tileRangeFor(rect);
      for (let ty = y0; ty <= y1; ty++) {
        for (let tx = x0; tx <= x1; tx++) {
          if (!isSolidTile(tx, ty)) continue;
          const tile = { x: tx * TILE, y: ty * TILE, w: TILE, h: TILE };
          if (rectsOverlap(rect, tile)) {
            if (dy > 0) {
              entity.y = tile.y - entity.h;
              result.hitGround = true;
            } else {
              entity.y = tile.y + TILE;
              result.hitCeiling = true;
            }
            rect.y = entity.y;
          }
        }
      }
    }
    return result;
  }

  function isLadderAt(rect) {
    const { x0, x1, y0, y1 } = tileRangeFor(rect);
    for (let ty = y0; ty <= y1; ty++) {
      for (let tx = x0; tx <= x1; tx++) {
        if (world.ladderSet.has(tx + ',' + ty)) return true;
      }
    }
    return false;
  }

  function nearObject(a, b, range = 20) {
    return Math.abs((a.x + a.w / 2) - (b.x + (b.w || TILE) / 2)) < range &&
           Math.abs((a.y + a.h / 2) - (b.y + (b.h || TILE) / 2)) < range;
  }

  // ------------------------------------------------------------------
  // PLAYER
  // ------------------------------------------------------------------
  const player = {
    x: world.spawn.x, y: world.spawn.y, w: 22, h: 28,
    vx: 0, vy: 0, onGround: false, onLadder: false,
    facing: 1, keyCount: 0,
    walkCycle: 0, squash: 0, // squash: 0=normal, +ve = stretched(jump), -ve = squashed(land)
    footstepTimer: 0,
  };
  function playerRect() { return { x: player.x, y: player.y, w: player.w, h: player.h }; }

  let cameraX = 0, cameraY = 0;
  let hasWon = false;
  let winTimer = 0;
  let lastTime = performance.now();
  let interactCooldown = 0;

  const keys = new Set();
  let jumpHeld = false;

  function setBanner(text, ms = 0) {
    banner.textContent = text;
    banner.style.display = text ? 'block' : 'none';
    if (ms > 0) {
      clearTimeout(setBanner._t);
      setBanner._t = setTimeout(() => { banner.style.display = 'none'; }, ms);
    }
  }
  function setZoneBanner(text) {
    zoneBannerEl.textContent = text;
    zoneBannerEl.style.display = text ? 'block' : 'none';
    clearTimeout(setZoneBanner._t);
    setZoneBanner._t = setTimeout(() => { zoneBannerEl.style.display = 'none'; }, 2600);
  }

  function getDoorOpen() {
    return world.switches.every(s => s.on) && player.keyCount >= 1;
  }

  function handleInteract() {
    if (interactCooldown > 0) return;
    interactCooldown = 0.2;
    const pr = playerRect();

    for (const k of world.keys) {
      if (!k.taken && rectsOverlap(pr, { x: k.x, y: k.y, w: 16, h: 16 })) {
        k.taken = true;
        player.keyCount += 1;
        setBanner('เก็บกุญแจแล้ว', 1400);
        spawnParticles(k.x + 8, k.y + 8, 16, { color: '#facc15', speed: 160, life: 0.5, upBias: 60 });
        return;
      }
    }

    for (const s of world.switches) {
      if (!s.on && nearObject(pr, { x: s.x, y: s.y, w: TILE, h: TILE }, 28)) {
        s.on = true;
        setBanner('สวิตช์ทำงาน (' + world.switches.filter(x => x.on).length + '/' + world.switches.length + ')', 1400);
        spawnParticles(s.x + 16, s.y + 16, 20, { color: '#4ade80', speed: 140, life: 0.45, upBias: 40 });
        return;
      }
    }

    for (const b of world.boxes) {
      const boxRect = { x: b.x, y: b.y, w: TILE, h: TILE };
      if (nearObject(pr, boxRect, 30) && player.onGround) {
        let dir = 0;
        if (keys.has('ArrowRight') || keys.has('KeyD')) dir = 1;
        if (keys.has('ArrowLeft') || keys.has('KeyA')) dir = -1;
        if (dir === 0) continue;
        const targetTx = Math.round(b.x / TILE) + dir;
        const ty = Math.round(b.y / TILE);
        const blockedByWall = isSolidTile(targetTx, ty);
        const blockedByBox = world.boxes.some(ob => ob !== b && Math.round(ob.x / TILE) === targetTx && Math.round(ob.y / TILE) === ty);
        if (!blockedByWall && !blockedByBox) {
          b.x += dir * TILE;
          b.vy = 0;
          setBanner('ดันกล่อง', 900);
        }
        return;
      }
    }
  }

  function updateBoxes(dt) {
    for (const b of world.boxes) {
      const wasGround = b._grounded;
      b.vy = (b.vy || 0) + GRAVITY * dt;
      const res = moveAndCollide(b, 0, b.vy * dt);
      if (res.hitGround) {
        if (!wasGround && b.vy > 200) {
          spawnParticles(b.x + TILE / 2, b.y + TILE, 6, { color: '#92400e', speed: 70, life: 0.3, gravityScale: 1.4, upBias: 20 });
          b.squash = 0.25;
        }
        b.vy = 0;
        b._grounded = true;
      } else {
        b._grounded = false;
      }
      if (b.squash > 0) b.squash = Math.max(0, b.squash - dt * 1.5);
    }
  }

  function updateMovingPlatforms(dt) {
    for (const p of world.movingPlatforms) {
      p.t += dt;
      const prevX = p.x, prevY = p.y;
      if (p.axis === 'x') p.x = p.baseX + Math.sin(p.t * p.speed) * p.amp;
      else p.y = p.baseY + Math.sin(p.t * p.speed) * p.amp;
      p.dx = p.x - prevX;
      p.dy = p.y - prevY;
    }
  }

  function carryPlayerOnPlatforms() {
    for (const p of world.movingPlatforms) {
      const plat = { x: p.x, y: p.y, w: p.w, h: p.h };
      const feet = { x: player.x + 3, y: player.y + player.h, w: player.w - 6, h: 6 };
      if (rectsOverlap(feet, plat) && player.vy >= 0) {
        player.y = p.y - player.h;
        player.x += p.dx;
        player.vy = 0;
        player.onGround = true;
      }
    }
  }

  function updateDoorsAndWin(dt) {
    const open = getDoorOpen();
    for (const d of world.doors) {
      d.open = open;
      const target = open ? 1 : 0;
      const prevAnim = d.anim;
      d.anim += (target - d.anim) * Math.min(1, dt * 6);
      if (prevAnim < 0.5 && d.anim >= 0.5) {
        spawnParticles(d.x + TILE / 2, d.y + TILE, 18, { color: '#86efac', speed: 110, life: 0.5, upBias: 70 });
      }
      // collision only when mostly closed
      if (d.anim < 0.5) {
        const doorRect = { x: d.x, y: d.y, w: TILE, h: TILE * 2 };
        if (rectsOverlap(playerRect(), doorRect)) {
          if (player.vx > 0 || player.x + player.w / 2 < d.x + TILE / 2) player.x = d.x - player.w;
          else player.x = d.x + TILE;
        }
      }
    }
    if (!hasWon && world.goal && world.doors.length && world.doors[0].anim > 0.85) {
      if (rectsOverlap(playerRect(), world.goal)) {
        hasWon = true;
        winTimer = 2.2;
        setBanner('ชนะแล้ว! 🎉');
      }
    }
  }

  function updateZoneBanner() {
    const tileX = Math.floor(player.x / TILE);
    let idx = 0;
    for (let i = 0; i < ZONES.length; i++) if (tileX >= ZONES[i].x) idx = i;
    if (idx !== currentZoneIdx) {
      currentZoneIdx = idx;
      setZoneBanner(ZONES[idx].label);
    }
  }

  function updatePlayer(dt) {
    const left = keys.has('ArrowLeft') || keys.has('KeyA');
    const right = keys.has('ArrowRight') || keys.has('KeyD');
    const up = keys.has('ArrowUp') || keys.has('KeyW') || keys.has('Space');
    const down = keys.has('ArrowDown') || keys.has('KeyS');

    const climbing = isLadderAt(playerRect());
    player.onLadder = climbing;

    if (climbing) {
      player.vy = 0;
      if (up) player.y -= CLIMB_SPEED * dt;
      if (down) player.y += CLIMB_SPEED * dt;
    } else {
      player.vy += GRAVITY * dt;
      if (jumpHeld && player.onGround) {
        player.vy = -JUMP_SPEED;
        player.onGround = false;
        player.squash = 0.3; // stretch on jump
        spawnParticles(player.x + player.w / 2, player.y + player.h, 8, { color: '#cbd5e1', speed: 90, life: 0.3, upBias: 10 });
      }
    }

    player.vx = 0;
    if (left) { player.vx = -MOVE_SPEED; player.facing = -1; }
    if (right) { player.vx = MOVE_SPEED; player.facing = 1; }

    moveAndCollide(player, player.vx * dt, 0);
    const wasGround = player.onGround;
    const vRes = moveAndCollide(player, 0, player.vy * dt);
    if (vRes.hitGround) {
      player.onGround = true;
      if (player.vy > 250) {
        player.squash = -0.3; // squash on landing
        spawnParticles(player.x + player.w / 2, player.y + player.h, 10, { color: '#cbd5e1', speed: 100, life: 0.35, upBias: 20 });
      }
      player.vy = 0;
    } else if (!climbing) {
      player.onGround = false;
    }
    if (vRes.hitCeiling) player.vy = 0;

    carryPlayerOnPlatforms();

    // footstep dust
    if (player.onGround && Math.abs(player.vx) > 10 && !climbing) {
      player.footstepTimer -= dt;
      if (player.footstepTimer <= 0) {
        player.footstepTimer = 0.14;
        spawnParticles(player.x + player.w / 2, player.y + player.h, 2, { color: '#94a3b8', speed: 40, life: 0.25, gravityScale: 0.5, upBias: 10 });
      }
    } else {
      player.footstepTimer = 0;
    }

    // animation timers
    if (player.onGround && Math.abs(player.vx) > 10) player.walkCycle += dt * 10;
    else player.walkCycle += dt * 2; // idle bob, slower
    if (player.squash !== 0) {
      player.squash += (0 - player.squash) * Math.min(1, dt * 8);
      if (Math.abs(player.squash) < 0.01) player.squash = 0;
    }

    updateDoorsAndWin(dt);
    updateZoneBanner();

    player.x = Math.max(0, Math.min(player.x, world.width * TILE - player.w));
    player.y = Math.max(0, Math.min(player.y, world.height * TILE - player.h));
  }

  // ------------------------------------------------------------------
  // RENDER
  // ------------------------------------------------------------------
  function resize() {
    canvas.width = innerWidth * devicePixelRatio;
    canvas.height = innerHeight * devicePixelRatio;
    canvas.style.width = innerWidth + 'px';
    canvas.style.height = innerHeight + 'px';
    ctx.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
  }
  addEventListener('resize', resize);
  resize();

  function drawBackground() {
    const grad = ctx.createLinearGradient(0, 0, 0, innerHeight);
    grad.addColorStop(0, '#0f172a');
    grad.addColorStop(1, '#1e3a8a');
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, innerWidth, innerHeight);
  }

  function drawWorld(camX, camY) {
    const x0 = Math.max(0, Math.floor(camX / TILE) - 1);
    const x1 = Math.min(world.width - 1, Math.ceil((camX + innerWidth) / TILE) + 1);
    const y0 = Math.max(0, Math.floor(camY / TILE) - 1);
    const y1 = Math.min(world.height - 1, Math.ceil((camY + innerHeight) / TILE) + 1);

    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        if (!world.solid[y][x]) continue;
        const sx = x * TILE - camX, sy = y * TILE - camY;
        ctx.fillStyle = '#475569';
        ctx.fillRect(sx, sy, TILE, TILE);
        ctx.fillStyle = 'rgba(255,255,255,0.08)';
        ctx.fillRect(sx, sy, TILE, 4);
      }
    }

    ctx.fillStyle = '#f59e0b';
    for (const key of world.ladderSet) {
      const [lx, ly] = key.split(',').map(Number);
      if (lx < x0 || lx > x1 || ly < y0 || ly > y1) continue;
      const x = lx * TILE - camX, y = ly * TILE - camY;
      ctx.fillRect(x + 12, y, 8, TILE);
      ctx.fillRect(x + 4, y + 8, 24, 4);
      ctx.fillRect(x + 4, y + 20, 24, 4);
    }

    for (const b of world.boxes) {
      const sq = b.squash || 0;
      const w = TILE + sq * TILE, h = TILE - sq * TILE;
      const ox = (TILE - w) / 2, oy = TILE - h;
      ctx.fillStyle = '#d97706';
      ctx.fillRect(b.x - camX + ox, b.y - camY + oy, w, h);
      ctx.strokeStyle = '#fcd34d';
      ctx.strokeRect(b.x - camX + ox + 2, b.y - camY + oy + 2, w - 4, h - 4);
    }

    for (const s of world.switches) {
      s.anim += ((s.on ? 1 : 0) - s.anim) * 0.2;
      ctx.fillStyle = s.on ? '#22c55e' : '#ef4444';
      ctx.fillRect(s.x - camX + 6, s.y - camY + 18, 20, 8);
      ctx.fillStyle = '#1f2937';
      const pressDepth = s.anim * 6;
      ctx.fillRect(s.x - camX + 11, s.y - camY + 8 + pressDepth, 10, 14 - pressDepth);
    }

    for (const k of world.keys) {
      if (k.taken) continue;
      const bob = Math.sin(performance.now() / 300 + k.bob) * 3;
      ctx.fillStyle = '#facc15';
      ctx.beginPath();
      ctx.arc(k.x - camX + 8, k.y - camY + 8 + bob, 7, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillRect(k.x - camX + 11, k.y - camY + 7 + bob, 12, 3);
      ctx.fillRect(k.x - camX + 19, k.y - camY + 4 + bob, 3, 10);
    }

    for (const d of world.doors) {
      ctx.fillStyle = d.open ? '#10b981' : '#7c3aed';
      ctx.fillRect(d.x - camX, d.y - camY, TILE, TILE * 2);
      const slide = d.anim * (TILE * 2 - 6);
      ctx.save();
      ctx.beginPath();
      ctx.rect(d.x - camX, d.y - camY, TILE, TILE * 2);
      ctx.clip();
      ctx.fillStyle = 'rgba(17,24,39,0.85)';
      ctx.fillRect(d.x - camX + 4, d.y - camY - slide, TILE - 8, TILE * 2 - 8);
      ctx.restore();
    }

    if (world.goal) {
      const pulse = 0.5 + Math.sin(performance.now() / 250) * 0.5;
      ctx.fillStyle = `rgba(34,197,94,${0.25 + pulse * 0.25})`;
      ctx.fillRect(world.goal.x - camX, world.goal.y - camY - TILE, TILE, TILE * 2);
      ctx.strokeStyle = '#4ade80';
      ctx.strokeRect(world.goal.x - camX + 2, world.goal.y - camY - TILE + 2, TILE - 4, TILE * 2 - 4);
    }

    ctx.fillStyle = '#38bdf8';
    for (const p of world.movingPlatforms) {
      ctx.fillRect(p.x - camX, p.y - camY, p.w, p.h);
      ctx.fillStyle = 'rgba(255,255,255,0.25)';
      ctx.fillRect(p.x - camX, p.y - camY, p.w, 3);
      ctx.fillStyle = '#38bdf8';
    }
  }

  function drawPlayer(camX, camY) {
    const sq = player.squash;
    const w = player.w + Math.max(0, sq) * 10 - Math.max(0, -sq) * 4;
    const h = player.h - Math.max(0, sq) * 8 + Math.max(0, -sq) * 6;
    const ox = (player.w - w) / 2;
    const oy = player.h - h;
    const px = player.x - camX + ox;
    const py = player.y - camY + oy;

    ctx.fillStyle = '#eab308';
    ctx.fillRect(px, py, w, h);

    // simple walk-cycle legs
    if (player.onGround && Math.abs(player.vx) > 10) {
      const swing = Math.sin(player.walkCycle) * 4;
      ctx.fillStyle = '#b45309';
      ctx.fillRect(px + 2, py + h - 4, 6, 4 + swing);
      ctx.fillRect(px + w - 8, py + h - 4, 6, 4 - swing);
    }

    ctx.fillStyle = '#111827';
    const eyeOffset = player.facing > 0 ? 0 : -3;
    ctx.fillRect(px + 5 + eyeOffset, py + 7, 3, 3);
    ctx.fillRect(px + 14 + eyeOffset, py + 7, 3, 3);
  }

  function updateHUD() {
    const switchesOn = world.switches.filter(s => s.on).length;
    hud.innerHTML = `
      <b>2D Puzzle — v2</b><br>
      🔑 Key: ${player.keyCount}<br>
      🔘 Switch: ${switchesOn}/${world.switches.length}<br>
      🚪 Door: ${getDoorOpen() ? 'Open' : 'Closed'}<br>
      ${hasWon ? '<b>เคลียร์ฉากแล้ว 🎉</b>' : 'เก็บกุญแจ + กดสวิตช์ให้ครบ + ไปประตู'}
    `;
  }

  function loop(now) {
    const dt = Math.min(0.033, (now - lastTime) / 1000);
    lastTime = now;

    if (interactCooldown > 0) interactCooldown -= dt;

    updateMovingPlatforms(dt);
    updateBoxes(dt);
    updatePlayer(dt);
    updateParticles(dt);

    if (hasWon && winTimer > 0) {
      winTimer -= dt;
      if (Math.random() < 0.6) {
        spawnParticles(
          player.x + Math.random() * 200 - 100,
          player.y - 60,
          3,
          { color: ['#f87171', '#facc15', '#4ade80', '#60a5fa', '#f472b6'][Math.floor(Math.random() * 5)], speed: 60, life: 1.2, gravityScale: 0.4, upBias: 60 }
        );
      }
    }

    cameraX = Math.max(0, Math.min(player.x - innerWidth / 2, world.width * TILE - innerWidth));
    cameraY = Math.max(0, Math.min(player.y - innerHeight / 2, world.height * TILE - innerHeight));
    if (world.width * TILE < innerWidth) cameraX = -(innerWidth - world.width * TILE) / 2;
    if (world.height * TILE < innerHeight) cameraY = -(innerHeight - world.height * TILE) / 2;

    drawBackground();
    drawWorld(cameraX, cameraY);
    drawPlayer(cameraX, cameraY);
    drawParticles(cameraX, cameraY);
    updateHUD();

    requestAnimationFrame(loop);
  }

  addEventListener('keydown', (e) => {
    keys.add(e.code);
    if (e.code === 'KeyE') handleInteract();
    if (e.code === 'Space' || e.code === 'KeyW' || e.code === 'ArrowUp') jumpHeld = true;
    if (['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Space'].includes(e.code)) e.preventDefault();
  });
  addEventListener('keyup', (e) => {
    keys.delete(e.code);
    if (e.code === 'Space' || e.code === 'KeyW' || e.code === 'ArrowUp') jumpHeld = false;
  });

  player.x = world.spawn.x;
  player.y = world.spawn.y;

  setBanner('เก็บกุญแจ + กดสวิตช์ให้ครบ 2/2 + ไปประตู', 2400);
  requestAnimationFrame(loop);
})();
</script>
</body>
</html>
