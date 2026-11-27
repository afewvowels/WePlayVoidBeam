-- WePlay: Void Beam Equipment
--
-- A charge-only battery module; this script does everything else:
--   * every 30 ticks: find who is wearing (or driving with) a void beam
--   * targeting: the beam stays on its target until it dies or leaves range,
--     then picks the enemy closest to its singularity, so one black hole can
--     keep feeding for as long as there's something to pull in
--   * the beam ends in a singularity that pulls units in, holds them in a
--     slow orbit near the center, damages everything inside and swallows
--     corpses; fed singularities crawl toward the target and grow
--   * a singularity the beam leaves starves for 2 seconds, then collapses
--     and flings what it held back out

local beamlib = require("__WePlayBeamLib__/beamlib")
local B = beamlib.beam

local EQ = "wp-void-beam-equipment"

local SCAN_TICKS = 30        -- wearer discovery
local TARGET_TICKS = 10      -- target checks
local DAMAGE_TICKS = 10      -- damage is dealt in chunks this often
local PULL_TICKS = 2         -- pull, hold and drift run this often

local BEAM_DPS = 40          -- on the beam's target, before multiplier and research
local SING_DPS = 60          -- at the center of a full-size singularity, fading to 0 at the edge

local R_OUT = 5              -- pull radius at birth (tiles)
local R_IN = 1.6             -- hold radius at birth
local GROW_MAX = 0.6         -- fully grown singularities are 1.6x bigger
local GROW_TICKS = 600       -- ticks of feeding to grow fully
local KILL_GROWTH = 0.04     -- every swallowed enemy feeds it this much growth

local OPEN_TICKS = 20
local STARVE_TICKS = 120
local COLLAPSE_TICKS = 28    -- matches the suck before the collapse sound's thump

local DRIFT = 1.5 / 60       -- tiles per tick a fed singularity crawls toward its target
local PULL = 0.07            -- tiles per tick at the edge of the pull radius, for a small biter
local ORBIT = 0.035          -- radians per tick held enemies circle the center
local STICKER_TICKS = 10

local CORE = 1.4             -- sphere diameter at birth (tiles)

-- The look is tilted: the accretion disk, the orbits and the shockwave lie in
-- a plane tipped 55 degrees toward the camera, so their far half passes behind
-- the sphere. Must match tools/make_singularity.py.
local TILT_C, TILT_S = math.cos(math.rad(55)), math.sin(math.rad(55))
local SWIRL_FRAMES = 32      -- swirl sheets: one third of a turn (3-fold symmetric)
local SWIRL_SIZE = 2.9       -- swirl sprite width / sphere diameter
local SPHERE_FILL = 0.94     -- sphere content / sprite width

-- Scribbled orbits: a calm, tidy belt while fed; when starving the extra
-- orbits fade in and all of them tip, stretch and precess faster.
-- Cost is roughly orbits x segs x layers render objects, moved every `every` ticks.
local DETAIL = {
  low = {orbits = 6, calm = 4, segs = 10, glow = false, every = 3},
  medium = {orbits = 10, calm = 6, segs = 14, glow = false, every = 2},
  high = {orbits = 14, calm = 8, segs = 18, glow = true, every = 2},
  ultra = {orbits = 16, calm = 9, segs = 22, glow = true, every = 1},
}
local ORBIT_COLOR = {r = 1, g = 0.63, b = 1}
local SWIRL_RATE = 0.46      -- swirl frames per tick while fed (about 1.7 degrees)
local BREATH = 0.045         -- fed singularities breathe 4.5% in and out
local BREATH_TICKS = 64      -- once per this many ticks
local WILD_EASE = 1 / 45     -- how fast the orbits go wild or calm down

local TYPES = {"unit", "unit-spawner", "turret", "spider-unit", "segmented-unit"}
local DIED_FILTER = {
  {filter = "type", type = "unit"},
  {filter = "type", type = "unit-spawner", mode = "or"},
  {filter = "type", type = "turret", mode = "or"},
  {filter = "type", type = "spider-unit", mode = "or"},
}

---------------------------------------------------------------------------
-- small helpers

local function dist(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function setting(name)
  return settings.global[name].value
end

local function joules_per_tick()
  return settings.startup["wp-void-power-kw"].value * 1000 / 60
end

local function damage_type()
  return setting("wp-void-damage-type") == "laser" and "laser" or "wp-void"
end

-- research: laser weapon damage bonus applies either way
local function damage_scale(force)
  local bonus = 0
  if force and force.valid then bonus = force.get_ammo_damage_modifier("laser") end
  return setting("wp-void-damage-multiplier") * (1 + bonus)
end

local enemy_cache = {}  -- force index -> {tick, list}; rebuilt on demand, never saved

local function enemy_forces(force)
  local c = enemy_cache[force.index]
  if c and game.tick - c.tick < 600 then return c.list end
  local list = {}
  for _, f in pairs(game.forces) do
    if f ~= force and force.is_enemy(f) then list[#list + 1] = f end
  end
  enemy_cache[force.index] = {tick = game.tick, list = list}
  return list
end

local function find_enemies(surface, pos, radius, force, types, limit)
  local forces = enemy_forces(force)
  if not forces[1] then return {} end
  return surface.find_entities_filtered{
    position = pos, radius = radius, force = forces, type = types or TYPES, limit = limit,
  }
end

local size_cache = {}  -- entity name -> pull factor (1 for small biters, less for big things)

local function pull_factor(e)
  if setting("wp-void-pull-ignores-size") then return 1 end
  local f = size_cache[e.name]
  if not f then
    local hp = e.max_health or 15
    f = math.min(1, math.sqrt(40 / math.max(hp, 1)))
    size_cache[e.name] = f
  end
  return f
end

local function ease_out(t) return 1 - (1 - t) * (1 - t) end

local function smoothstep(e0, e1, x)
  local t = math.max(0, math.min(1, (x - e0) / (e1 - e0)))
  return t * t * (3 - 2 * t)
end

-- roughly normal, mean 0, standard deviation sd
local function gauss(sd)
  return (math.random() + math.random() + math.random() - 1.5) * 2 * sd
end

local function detail()
  return DETAIL[setting("wp-void-detail")] or DETAIL.medium
end

---------------------------------------------------------------------------
-- storage

local function init_storage()
  storage.wearers = storage.wearers or {}   -- key (unit number) -> wearer
  storage.sings = storage.sings or {}       -- id -> singularity
  storage.next_sing = storage.next_sing or 1
  storage.flings = storage.flings or {}     -- enemies thrown out by a collapse
  storage.fx = storage.fx or {}             -- short animations (collapse shockwaves)
end

---------------------------------------------------------------------------
-- singularity

local function sing_scale(s)
  return 1 + GROW_MAX * s.g
end

local function sing_radii(s)
  local k = sing_scale(s)
  return R_OUT * k, R_IN * k
end

local function new_orbits(d)
  local list = {}
  for i = 1, d.orbits do
    local r = math.random
    list[i] = {
      rc = 0.55 + 0.09 * r(), rw = 0.5 + 0.28 * r(),         -- radius (x sphere diameter)
      ic = math.rad(gauss(4)), iw = math.rad(gauss(14)),     -- tip of the orbit's plane
      ec = 0.03 * r(), ew = 0.1 * r(),                       -- how oval
      node = r() * 2 * math.pi, ns = (0.005 + 0.015 * r()) * (r() < 0.5 and -1 or 1),
      peri = r() * 2 * math.pi, bright = 0.45 + 0.55 * r(),
      calm = i <= d.calm,
      start = r() * 2 * math.pi, drift = 0.015 + 0.03 * r(),
      span = r() < 0.6 and 2 * math.pi or 3.8 + 1.8 * r(),   -- some are partial arcs
    }
  end
  return list
end

local function new_sing(surface, pos, force, owner)
  local id = storage.next_sing
  storage.next_sing = id + 1
  local d = detail()
  local s = {
    id = id, surface = surface, x = pos.x, y = pos.y, force = force, owner = owner,
    state = "waiting",   -- waiting (beam still growing out) -> opening -> fed / starving -> collapsing
    t = 0, g = 0, held = {},
    wild = 0, frame = math.random() * SWIRL_FRAMES,
    orbits = new_orbits(d), segs = d.segs, glow = d.glow, every = d.every,
  }
  storage.sings[id] = s
  return s
end

local function make_renders(s)
  local pos = {x = s.x, y = s.y}
  local function sprite(name, layer, tint)
    return rendering.draw_sprite{
      sprite = name, surface = s.surface, target = pos,
      render_layer = layer, tint = tint, x_scale = 0.01, y_scale = 0.01,
    }
  end
  local function anim(name, layer)
    return rendering.draw_animation{
      animation = name, surface = s.surface, target = pos, render_layer = layer,
      tint = {r = 0.6, g = 0.18, b = 1, a = 1}, x_scale = 0.01, y_scale = 0.01,
      animation_speed = 0, animation_offset = math.floor(s.frame),
    }
  end
  -- drawn bottom to top: shadow, far half of the disk, sphere, near half
  -- (sphere and near half share a layer: creation order puts the near half on top)
  s.r = {
    halo = sprite("wp-void-halo", "smoke", {r = 0, g = 0, b = 0, a = 0.45}),
    back = anim("wp-void-swirl-back", "air-object"),
    sphere = sprite("wp-void-sphere", "light-effect"),  -- above the beam's black core
    front = anim("wp-void-swirl-front", "light-effect"),
  }
  local layers = {{width = 0.05, color = ORBIT_COLOR, intensity = 0.55, sprite = "wp-beamlib-core"}}
  if s.glow then
    layers[2] = {width = 0.2, color = ORBIT_COLOR, intensity = 0.12, sprite = "wp-beamlib-soft"}
  end
  -- orbits: segments behind the sphere (z < 0) go under it, the rest over it
  s.ribbon = beamlib.ribbon.new{
    surface = s.surface, layers = layers, steps = 8,
    split = {front = "light-effect", back = "air-object"},
  }
  s.light = rendering.draw_light{
    sprite = "utility/light_medium", surface = s.surface, target = pos,
    intensity = 0, scale = 3, color = {r = 0.6, g = 0.2, b = 1},
  }
end

local function destroy_renders(s)
  for _, o in pairs(s.r or {}) do if o.valid then o.destroy() end end
  if s.ribbon then beamlib.ribbon.destroy(s.ribbon) end
  if s.light and s.light.valid then s.light.destroy() end
  s.r, s.ribbon, s.light = nil, nil, nil
end

local scratch = {}  -- reused segment tables (never saved; filled and drawn within one call)

-- Orbit segments for this tick. dt = ticks since the last draw, d = sphere diameter (tiles).
local function draw_orbits(s, dt, d, alpha)
  local wild, cx, cy = s.wild, s.x, s.y
  local n, count = s.segs, 0
  local w = d / CORE
  for _, o in ipairs(s.orbits) do
    -- integrate motion so wildness changes speed without jumps
    o.node = o.node + o.ns * (1 + 3 * wild) * dt
    o.start = o.start + o.drift * (1 + 2 * wild) * dt
    local vis = alpha * o.bright * (o.calm and 1 or wild)
    if vis > 0.03 then
      local r = (o.rc + (o.rw - o.rc) * wild) * d
      local inc = o.ic + (o.iw - o.ic) * wild
      local e = o.ec + (o.ew - o.ec) * wild
      local ux, uy = math.cos(o.node), math.sin(o.node)
      local ci, si = math.cos(inc), math.sin(inc)
      local full = o.span >= 6.28
      local px, py, pz
      for k = 0, n do
        local a = o.start + o.span * k / n
        local rad = r * (1 - e * math.cos(a - o.peri))
        local x, y = rad * math.cos(a), rad * math.sin(a)
        -- tip the orbit about the axis (ux, uy) in the disk plane
        local dd = x * ux + y * uy
        local qx, qy = x - dd * ux, y - dd * uy
        local side = qx * -uy + qy * ux
        local x2, y2, z2 = dd * ux + qx * ci, dd * uy + qy * ci, side * si
        -- camera looks down from the south at the tilt
        local sx, sy = x2, y2 * TILT_C - z2 * TILT_S
        local depth = y2 * TILT_S + z2 * TILT_C
        if k > 0 then
          count = count + 1
          local seg = scratch[count]
          if not seg then
            seg = {a = {}, b = {}}
            scratch[count] = seg
          end
          seg.a.x, seg.a.y = cx + px, cy + py
          seg.b.x, seg.b.y = cx + sx, cy + sy
          seg.z = (pz + depth) >= 0 and 1 or -1
          seg.w = w
          local f = full and 1 or math.sin(math.pi * (k - 0.5) / n) ^ 0.7
          seg.i = vis * f
        end
        px, py, pz = sx, sy, depth
      end
    end
  end
  beamlib.ribbon.set_segments(s.ribbon, scratch, count)
end

-- open: 0..1 size, bright: swirl brightness, rate: swirl frames per tick, breath: size wobble
local function draw_sing(s, tick, open, bright, rate, breath)
  local r = s.r
  if not r then return end
  local d = CORE * sing_scale(s) * open * breath
  local pos = {x = s.x, y = s.y}
  s.frame = (s.frame + rate) % SWIRL_FRAMES
  local function put(o, sx, sy)
    if not o.valid then return end
    o.target = pos
    o.x_scale, o.y_scale = sx, sy or sx
  end
  local out = sing_radii(s) * open
  put(r.halo, out * 1.6)
  r.halo.color = {r = 0, g = 0, b = 0, a = 0.45 * math.min(1, bright)}
  local b = math.min(1.2, bright)
  local tint = {r = 0.6 * b, g = 0.18 * b, b = b, a = b}
  for _, o in pairs{r.back, r.front} do
    put(o, d * SWIRL_SIZE)
    if o.valid then
      o.animation_offset = math.floor(s.frame)
      o.color = tint
    end
  end
  put(r.sphere, d / SPHERE_FILL)
  if s.ribbon and (tick % s.every == 0 or s.state == "collapsing" or s.state == "opening") then
    local dt = math.min(10, tick - (s.orbit_tick or (tick - 1)))
    s.orbit_tick = tick
    draw_orbits(s, dt, d, 0.6 + 0.4 * math.min(1, bright))
  end
  if s.light and s.light.valid then
    s.light.target = pos
    s.light.intensity = 0.7 * math.min(1, bright) * open
    s.light.scale = 2 + out * 0.6
  end
end

local function start_open(s)
  s.state, s.t = "opening", 0
  make_renders(s)
  s.surface.play_sound{path = "wp-void-open", position = {x = s.x, y = s.y}}
end

local function feed(s)
  if s.state == "starving" then s.state = "fed" end
  s.starve = nil
end

local function starve(s)
  if s.state == "waiting" then
    -- never opened: just drop it
    storage.sings[s.id] = nil
    return
  end
  if s.state == "fed" or s.state == "opening" then
    s.state, s.starve = "starving", STARVE_TICKS
  end
end

local function collapse(s)
  s.state, s.t = "collapsing", 0
  s.surface.play_sound{path = "wp-void-collapse", position = {x = s.x, y = s.y}}
end

local function finish_collapse(s)
  local pos = {x = s.x, y = s.y}
  local r_out = sing_radii(s)
  -- shockwave ring and flash
  if s.surface.valid then
    local ring = rendering.draw_sprite{
      sprite = "wp-void-ring", surface = s.surface, target = pos, render_layer = "light-effect",
      tint = {r = 1, g = 0.6, b = 1, a = 1}, x_scale = 0.5, y_scale = 0.5 * TILT_C,
    }
    local flash = rendering.draw_sprite{
      sprite = "wp-beamlib-dot", surface = s.surface, target = pos, render_layer = "light-effect",
      tint = {r = 1, g = 0.8, b = 1, a = 1}, x_scale = 3, y_scale = 3,
    }
    storage.fx[#storage.fx + 1] = {obj = ring, t = 0, life = 16, from = 0.5, to = r_out * 2.6, kind = "ring", squash = TILT_C}
    storage.fx[#storage.fx + 1] = {obj = flash, t = 0, life = 10, from = 3, to = 0.2, kind = "flash"}
    -- fling held and nearby enemies back out
    for _, u in pairs(find_enemies(s.surface, pos, r_out, s.force, {"unit"}, 80)) do
      local dx, dy = u.position.x - s.x, u.position.y - s.y
      local d = math.sqrt(dx * dx + dy * dy)
      if d < 0.05 then
        local a = math.random() * 2 * math.pi
        dx, dy, d = math.cos(a), math.sin(a), 1
      end
      local v = 0.35 * pull_factor(u)
      storage.flings[#storage.flings + 1] = {e = u, vx = dx / d * v, vy = dy / d * v, left = 10}
    end
  end
  destroy_renders(s)
  storage.sings[s.id] = nil
end

-- pull, hold and drift; dt = ticks since last run
local function pull_sing(s, dt, strength)
  local r_out, r_in = sing_radii(s)
  local center = {x = s.x, y = s.y}
  local units = find_enemies(s.surface, center, r_out, s.force, {"unit"}, 120)
  local seen = {}
  local stick = game.tick % STICKER_TICKS < dt
  for _, u in pairs(units) do
    local p = u.position
    local dx, dy = p.x - s.x, p.y - s.y
    local d = math.sqrt(dx * dx + dy * dy)
    local id = u.unit_number
    local h = s.held[id]
    local f = pull_factor(u)
    if h or d < r_in then
      -- held: slow orbit, spiraling in toward the core
      if not h then
        h = {ang = math.atan2(dy, dx), rad = d}
        s.held[id] = h
      end
      seen[id] = true
      h.ang = h.ang + ORBIT * dt * (1 + 0.8 * (1 - h.rad / r_in)) * strength
      h.rad = math.max(CORE * 0.5 * sing_scale(s), h.rad - 0.012 * dt * f * strength)
      if strength > 0.25 then
        u.teleport{x = s.x + math.cos(h.ang) * h.rad, y = s.y + math.sin(h.ang) * h.rad}
        if stick then s.surface.create_entity{name = "wp-void-hold", target = u, position = p} end
      end
    else
      -- pulled: stronger close in, with a little swirl so they spiral
      local step = PULL * dt * (0.5 + 0.8 * (1 - d / r_out)) * f * strength
      if d > 0.01 then
        local ux, uy = -dx / d, -dy / d
        step = math.min(step, d - r_in * 0.9)
        if step > 0 then
          u.teleport{x = p.x + ux * step - uy * step * 0.35, y = p.y + uy * step + ux * step * 0.35}
        end
      end
      if stick then s.surface.create_entity{name = "wp-void-slow", target = u, position = p} end
    end
  end
  for id in pairs(s.held) do
    if not seen[id] then s.held[id] = nil end
  end
end

local function damage_sing(s, strength)
  local r_out = sing_radii(s)
  local center = {x = s.x, y = s.y}
  local dtype = damage_type()
  local scale = damage_scale(s.force) * sing_scale(s) * strength
  local cause = s.cause and s.cause.valid and s.cause or nil
  for _, e in pairs(find_enemies(s.surface, center, r_out, s.force)) do
    if e.valid and e.is_entity_with_health and e.health and e.health > 0 then
      local d = dist(e.position, center)
      local k = math.max(0, 1 - d / r_out) ^ 1.5
      if k > 0 then
        e.damage(SING_DPS * DAMAGE_TICKS / 60 * k * scale, s.force, dtype, nil, cause)
      end
    end
  end
end

local function update_sings(tick)
  local pull_tick = tick % PULL_TICKS == 0
  local damage_tick = tick % DAMAGE_TICKS == 0
  for id, s in pairs(storage.sings) do
    if not s.surface.valid then
      destroy_renders(s)
      storage.sings[id] = nil
    elseif s.state ~= "waiting" then
      s.t = s.t + 1
      -- wildness eases toward its goal: calm while fed, wild while starving
      local goal = 0
      if s.state == "starving" then
        goal = smoothstep(0, 0.6, 1 - s.starve / STARVE_TICKS)
      elseif s.state == "collapsing" then
        goal = 1
      end
      s.wild = s.wild + math.max(-WILD_EASE, math.min(WILD_EASE, goal - s.wild))
      if s.state == "opening" then
        local o = ease_out(math.min(1, s.t / OPEN_TICKS))
        draw_sing(s, tick, o, 1, SWIRL_RATE, 1)
        if s.t >= OPEN_TICKS then s.state = "fed" end
        if pull_tick then pull_sing(s, PULL_TICKS, o) end
      elseif s.state == "fed" then
        s.g = math.min(1, s.g + 1 / GROW_TICKS)
        local breath = 1 + BREATH * math.sin(s.t * 2 * math.pi / BREATH_TICKS)
        draw_sing(s, tick, 1, 1, SWIRL_RATE, breath)
        if pull_tick then pull_sing(s, PULL_TICKS, 1) end
        if damage_tick then damage_sing(s, 1) end
      elseif s.state == "starving" then
        s.starve = s.starve - 1
        local f = math.max(0, s.starve / STARVE_TICKS)
        local u = 1 - f
        local breath = 1 + 0.02 * math.sin(s.t * 0.95) * u   -- the breathing turns ragged
        draw_sing(s, tick, 1, 1 - 0.6 * u, SWIRL_RATE * (1 - 0.7 * u), breath)
        if pull_tick then pull_sing(s, PULL_TICKS, 0.3 + 0.7 * f) end
        if damage_tick then damage_sing(s, f) end
        if s.starve <= 0 then collapse(s) end
      elseif s.state == "collapsing" then
        local u = math.min(1, s.t / COLLAPSE_TICKS)
        local o = 1 - u * u * u      -- shrinks slowly, then all at once
        draw_sing(s, tick, o, 0.4 + 0.8 * u, SWIRL_RATE * (1 + 5 * u), 1)
        if pull_tick then pull_sing(s, PULL_TICKS, 0.6 * (1 - u)) end
        if s.t >= COLLAPSE_TICKS then finish_collapse(s) end
      end
    end
  end
end

local function update_fx()
  for i = #storage.fx, 1, -1 do
    local f = storage.fx[i]
    f.t = f.t + 1
    local u = f.t / f.life
    if u >= 1 or not f.obj.valid then
      if f.obj.valid then f.obj.destroy() end
      table.remove(storage.fx, i)
    else
      local sc = f.from + (f.to - f.from) * ease_out(u)
      f.obj.x_scale, f.obj.y_scale = sc, sc * (f.squash or 1)
      local a = 1 - u
      if f.kind == "ring" then
        f.obj.color = {r = a, g = 0.6 * a, b = a, a = a}
      else
        f.obj.color = {r = a, g = 0.8 * a, b = a, a = a}
      end
    end
  end
  for i = #storage.flings, 1, -1 do
    local f = storage.flings[i]
    if f.e.valid and f.left > 0 then
      local p = f.e.position
      f.e.teleport{x = p.x + f.vx, y = p.y + f.vy}
      f.vx, f.vy, f.left = f.vx * 0.8, f.vy * 0.8, f.left - 1
    else
      table.remove(storage.flings, i)
    end
  end
end

---------------------------------------------------------------------------
-- wearers and their beams

local function beam_opts(w)
  local o = beamlib.presets.void()
  o.surface = w.entity.surface
  o.source = w.entity
  o.source_offset = w.entity.type == "character" and {0, -1.3} or {0, -0.8}
  o.target = w.aim
  o.light = nil  -- the singularity has its own light
  o.sparks.inward.radius = R_IN * 1.5
  o.sparks.inward.squash = TILT_C
  o.sound = {
    start = "wp-void-beam-start", stop = "wp-void-beam-stop",
    loop = {"wp-void-hum-1", "wp-void-hum-2", "wp-void-hum-3"},
    start_ticks = 20, loop_ticks = 60, volume = 0.8,
  }
  return o
end

local function release(w)
  w.target = nil
  if w.beam and not w.beam.released then B.release(w.beam) end
  local s = w.sing and storage.sings[w.sing]
  if s then starve(s) end
  w.sing = nil
end

local function drop_wearer(key)
  local w = storage.wearers[key]
  if not w then return end
  release(w)
  if w.beam then B.destroy(w.beam) end
  storage.wearers[key] = nil
end

local function valid_target(w, e, range)
  return e and e.valid and e.health and e.health > 0
    and e.surface == w.entity.surface and dist(e.position, w.entity.position) <= range + 2
end

-- a starving singularity of this wearer that the new target is inside, if any
local function adoptable(w, pos)
  for _, s in pairs(storage.sings) do
    if s.owner == w.key and s.state == "starving" and s.surface == w.entity.surface then
      local r_out = sing_radii(s)
      if dist(pos, s) <= r_out then return s end
    end
  end
end

local function nearest(list, pos, w, range)
  local best, bd
  local me = w.entity.position
  for _, e in pairs(list) do
    if e.valid and e.health and e.health > 0 and dist(e.position, me) <= range then
      local d = dist(e.position, pos)
      if not bd or d < bd then best, bd = e, d end
    end
  end
  return best
end

local function choose_target(w, range)
  local ent = w.entity
  local s = w.sing and storage.sings[w.sing]
  local t
  if s then
    local r_out = sing_radii(s)
    t = nearest(find_enemies(ent.surface, s, r_out * 1.6, ent.force), s, w, range)
  end
  t = t or nearest(find_enemies(ent.surface, ent.position, range, ent.force), ent.position, w, range)
  if not t then
    release(w)
    return
  end
  w.target = t
  local tp = t.position
  if s and dist(tp, s) <= sing_radii(s) then
    feed(s)  -- still inside the pull: keep feeding the same singularity
    return
  end
  if s then starve(s) end
  local old = adoptable(w, tp)
  if old then
    feed(old)
    w.sing = old.id
  else
    local n = new_sing(ent.surface, tp, ent.force, w.key)
    n.cause = ent
    w.sing = n.id
  end
end

local function sing_aim(w)
  local s = w.sing and storage.sings[w.sing]
  if s then return {x = s.x, y = s.y}, s end
  if w.target and w.target.valid then return w.target.position end
end

local function update_wearer(w, tick)
  local ent = w.entity
  if not (ent.valid and w.eq.valid) then return false end
  local range = setting("wp-void-range")

  if tick >= (w.next_check or 0) or (w.target and not w.target.valid) then
    w.next_check = tick + TARGET_TICKS
    local waiting = w.recharging and w.eq.energy < joules_per_tick() * 60
    if not waiting and not valid_target(w, w.target, range) then choose_target(w, range) end
  end
  if not w.target then
    if w.beam and w.beam.released and B.is_idle(w.beam) then
      B.destroy(w.beam)
      w.beam = nil
    end
    if w.beam then B.update(w.beam, tick) end
    return true
  end

  -- power
  local need = joules_per_tick()
  -- after running dry, wait for a second's worth before firing again, so a
  -- starved suit doesn't sputter the beam on and off every tick
  if w.recharging and w.eq.energy >= need * 60 then w.recharging = nil end
  if w.recharging or w.eq.energy < need then
    release(w)
    w.recharging = true
    w.next_check = tick + 30
    if w.beam then B.update(w.beam, tick) end
    return true
  end
  w.eq.energy = w.eq.energy - need

  local aim, s = sing_aim(w)
  w.aim = aim
  if not w.beam then
    w.beam = B.new(beam_opts(w))
    -- dark beads: the black core swells as they travel, swallowing the glow
    B.set_surges(w.beam, {
      min_gap = 50, max_gap = 140, speed = 6, length = 2.4, width = 1.8, intensity = 0.5,
      wobble = 0.12, flash = 0, radius = 0, helix_intensity = 0,
    }, tick)
  else
    B.set_target(w.beam, aim)
  end
  local b = w.beam

  if s then
    -- a fed singularity crawls toward the target
    if s.state ~= "starving" and s.state ~= "collapsing" and tick % PULL_TICKS == 0 then
      local tp = w.target.position
      local d = dist(tp, s)
      if d > 0.05 then
        local step = math.min(d, DRIFT * PULL_TICKS)
        s.x, s.y = s.x + (tp.x - s.x) / d * step, s.y + (tp.y - s.y) / d * step
      end
    end
    if s.state == "waiting" and B.reached(b) then start_open(s) end
    if b.sparks then b.sparks.inward.radius = sing_radii(s) * 0.45 end
  end

  B.update(b, tick)

  if tick % DAMAGE_TICKS == 0 and B.reached(b) and w.target.valid then
    w.target.damage(BEAM_DPS * DAMAGE_TICKS / 60 * damage_scale(ent.force), ent.force, damage_type(), nil, ent)
  end
  return true
end

-- who is wearing one right now: the driven vehicle's grid wins, else the armor
local function wearer_entity(player)
  local v = player.vehicle
  if v and v.valid and v.grid then
    local d = v.get_driver()
    if (d == player or d == player.character) and v.grid.find(EQ) then return v, v.grid.find(EQ) end
  end
  local c = player.character
  if c and c.valid then
    local g = c.grid
    if g then
      local eq = g.find(EQ)
      if eq then return c, eq end
    end
  end
end

local function scan()
  local seen = {}
  for _, player in pairs(game.connected_players) do
    local ent, eq = wearer_entity(player)
    if ent then
      local key = ent.unit_number
      seen[key] = true
      local w = storage.wearers[key]
      if not w then
        w = {key = key, entity = ent}
        storage.wearers[key] = w
      end
      w.eq = eq
    end
  end
  for key in pairs(storage.wearers) do
    if not seen[key] then drop_wearer(key) end
  end
end

local function on_tick(event)
  local tick = event.tick
  if tick % SCAN_TICKS == 0 then scan() end
  for key, w in pairs(storage.wearers) do
    if not update_wearer(w, tick) then drop_wearer(key) end
  end
  if next(storage.sings) then update_sings(tick) end
  if storage.fx[1] or storage.flings[1] then update_fx() end
end

---------------------------------------------------------------------------
-- events

script.on_init(init_storage)
script.on_configuration_changed(init_storage)
script.on_event(defines.events.on_tick, on_tick)

-- one per grid: extras go back to the player
script.on_event(defines.events.on_player_placed_equipment, function(event)
  local eq, grid = event.equipment, event.grid
  if not (eq.valid and eq.name == EQ and grid.valid) then return end
  if grid.count(EQ) <= 1 then return end
  local player = game.get_player(event.player_index)
  local taken = grid.take{equipment = eq}
  if player and taken then
    local stack = {name = taken.name, quality = taken.quality, count = 1}
    if player.insert(stack) == 0 then
      local at = player.character and player.character.position or player.position
      player.surface.spill_item_stack{position = at, stack = stack}
    end
    player.create_local_flying_text{text = {"wp-void.one-per-grid"}, create_at_cursor = true}
  end
end)

-- the black hole swallows what dies inside it: no corpse, and it grows a little
script.on_event(defines.events.on_post_entity_died, function(event)
  local pos = event.position
  for _, s in pairs(storage.sings) do
    if s.state ~= "waiting" and s.surface.valid and s.surface.index == event.surface_index then
      local r_out = sing_radii(s)
      if dist(pos, s) <= r_out then
        for _, c in pairs(event.corpses or {}) do
          if c.valid then c.destroy() end
        end
        s.g = math.min(1, s.g + KILL_GROWTH)
        s.surface.play_sound{path = "wp-void-swallow", position = pos}
        local w = storage.wearers[s.owner]
        if w and w.beam and w.sing == s.id then B.spark_burst(w.beam, 6) end
        return
      end
    end
  end
end, DIED_FILTER)
