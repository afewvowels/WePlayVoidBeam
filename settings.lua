data:extend{
  -- startup: the battery buffer is sized from it
  {
    type = "double-setting", name = "wp-void-power-kw", setting_type = "startup",
    default_value = 600, minimum_value = 0, maximum_value = 100000, order = "a",
  },
  -- map
  {
    type = "string-setting", name = "wp-void-damage-type", setting_type = "runtime-global",
    default_value = "void", allowed_values = {"void", "laser"}, order = "a",
  },
  {
    type = "double-setting", name = "wp-void-damage-multiplier", setting_type = "runtime-global",
    default_value = 1, minimum_value = 0.1, maximum_value = 10, order = "b",
  },
  {
    type = "double-setting", name = "wp-void-range", setting_type = "runtime-global",
    default_value = 25, minimum_value = 10, maximum_value = 60, order = "c",
  },
  {
    type = "string-setting", name = "wp-void-detail", setting_type = "runtime-global",
    default_value = "medium", allowed_values = {"low", "medium", "high", "ultra"}, order = "e",
  },
  {
    type = "bool-setting", name = "wp-void-pull-ignores-size", setting_type = "runtime-global",
    default_value = false, order = "d",
  },
}
