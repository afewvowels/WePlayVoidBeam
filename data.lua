local M = "__WePlayVoidBeam__"
local power_kw = settings.startup["wp-void-power-kw"].value
-- the buffer holds 4 seconds of firing; it refills at 1.5x the firing draw
local buffer_kj = math.max(power_kw * 4, 100)
local flow_kw = math.max(power_kw * 1.5, 50)

local function sprite(name, file, size, blend)
  return {
    type = "sprite", name = name, filename = M .. "/graphics/entity/" .. file,
    width = size, height = size, scale = 32 / size,  -- x_scale 1 = one tile across
    blend_mode = blend, draw_as_glow = blend == "additive" or nil,
    flags = {"no-crop"},
  }
end

-- tilted accretion swirl, one third of a turn in 32 frames; script steps the frames
local function swirl(name, file)
  return {
    type = "animation", name = name, filename = M .. "/graphics/entity/" .. file,
    width = 192, height = 192, frame_count = 32, line_length = 8, scale = 32 / 192,
    blend_mode = "additive", draw_as_glow = true, flags = {"no-crop"},
  }
end

local function sound(name, file, volume, extra)
  local s = {type = "sound", name = name, filename = M .. "/sound/" .. file, volume = volume}
  for k, v in pairs(extra or {}) do s[k] = v end
  return s
end

data:extend{
  {type = "damage-type", name = "wp-void"},

  {
    type = "battery-equipment",
    name = "wp-void-beam-equipment",
    sprite = {filename = M .. "/graphics/equipment/void-beam.png", width = 192, height = 192, priority = "medium", scale = 0.5},
    shape = {width = 3, height = 3, type = "full"},
    -- charge-only: the script spends the energy itself
    energy_source = {
      type = "electric",
      buffer_capacity = buffer_kj .. "kJ",
      input_flow_limit = flow_kw .. "kW",
      output_flow_limit = "0W",
      usage_priority = "secondary-input",
    },
    categories = {"armor"},
  },
  {
    type = "item",
    name = "wp-void-beam-equipment",
    icon = M .. "/graphics/icons/void-beam.png",
    icon_size = 64,
    place_as_equipment_result = "wp-void-beam-equipment",
    subgroup = "military-equipment",
    order = "b[active-defense]-z[void-beam]",
    stack_size = 10,
  },
  {
    type = "recipe",
    name = "wp-void-beam-equipment",
    enabled = false,
    energy_required = 30,
    ingredients = {
      {type = "item", name = "personal-laser-defense-equipment", amount = 2},
      {type = "item", name = "processing-unit", amount = 20},
      {type = "item", name = "low-density-structure", amount = 10},
      {type = "item", name = "battery", amount = 20},
    },
    results = {{type = "item", name = "wp-void-beam-equipment", amount = 1}},
  },
  {
    type = "technology",
    name = "wp-void-beam-equipment",
    icon = M .. "/graphics/technology/void-beam.png",
    icon_size = 256,
    prerequisites = {"personal-laser-defense-equipment", "utility-science-pack"},
    effects = {{type = "unlock-recipe", recipe = "wp-void-beam-equipment"}},
    unit = {
      count = 400,
      ingredients = {
        {"automation-science-pack", 1}, {"logistic-science-pack", 1}, {"military-science-pack", 1},
        {"chemical-science-pack", 1}, {"utility-science-pack", 1},
      },
      time = 30,
    },
  },

  -- refreshed by script while an enemy is inside the singularity
  {type = "sticker", name = "wp-void-slow", flags = {"not-on-map"}, duration_in_ticks = 20, target_movement_modifier = 0.35},
  {type = "sticker", name = "wp-void-hold", flags = {"not-on-map"}, duration_in_ticks = 20, target_movement_modifier = 0},

  sprite("wp-void-sphere", "sphere.png", 192, "normal"),
  sprite("wp-void-halo", "halo.png", 256, "normal"),
  sprite("wp-void-ring", "ring.png", 256, "additive"),
  swirl("wp-void-swirl-back", "swirl-back.png"),
  swirl("wp-void-swirl-front", "swirl-front.png"),

  sound("wp-void-hum-1", "void-hum-1.ogg", 0.45),
  sound("wp-void-hum-2", "void-hum-2.ogg", 0.45),
  sound("wp-void-hum-3", "void-hum-3.ogg", 0.45),
  sound("wp-void-beam-start", "void-beam-start.ogg", 0.5),
  sound("wp-void-beam-stop", "void-beam-stop.ogg", 0.45),
  sound("wp-void-open", "void-open.ogg", 0.6),
  sound("wp-void-collapse", "void-collapse.ogg", 0.7),
  sound("wp-void-swallow", "void-swallow.ogg", 0.5,
    {aggregation = {max_count = 3, remove = true, count_already_playing = true}}),
}
