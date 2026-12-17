// The bridge to the shared display logic: navstate.lua (the very file the KOReader plugin uses) runs in a small
// Lua interpreter (Fengari), so every screen of the phone's ride view is built by the same code as the e-reader's.
// Works in a browser (global `fengari`) and in node (require('fengari')) for the tests.
(function (root) {
  var fg = root.fengari || (typeof require === "function" ? require("fengari") : null);
  var lua = fg.lua, lauxlib = fg.lauxlib, lualib = fg.lualib, to = fg.to_luastring, from = fg.to_jsstring;

  // navstate.lua is written for LuaJIT (the e-reader); Fengari is Lua 5.3, which has no math.atan2: give it one.
  var SERIALISE = [
    'math.atan2 = math.atan2 or function(y, x) return math.atan(y, x) end',
    'local NavState = load(NAVSTATE_SRC, "navstate")()',
    'local function enc(v)',
    '  local t = type(v)',
    '  if t == "table" then',
    '    if next(v) == nil then return "[]" end',
    '    if #v > 0 then',
    '      local o, extra = {}, {}',
    '      for i = 1, #v do o[i] = enc(v[i]) end',
    '      for k, x in pairs(v) do if type(k) ~= "number" and type(x) ~= "function" then extra[#extra + 1] = enc(tostring(k)) .. ":" .. enc(x) end end',
    '      -- A list that also has names (a cell with an action): { "_a": [...], "action": ... }',
    '      if #extra > 0 then return \'{"_a":[\' .. table.concat(o, ",") .. "]," .. table.concat(extra, ",") .. "}" end',
    '      return "[" .. table.concat(o, ",") .. "]"',
    '    end',
    '    local o = {}',
    '    for k, x in pairs(v) do if type(x) ~= "function" then o[#o + 1] = enc(tostring(k)) .. ":" .. enc(x) end end',
    '    return "{" .. table.concat(o, ",") .. "}"',
    '  elseif t == "string" then',
    '    return \'"\' .. v:gsub(\'[%c"\\\\]\', function(c) return string.format("\\\\u%04x", c:byte()) end) .. \'"\'',
    '  elseif t == "number" then return (v ~= v or v == math.huge or v == -math.huge) and "null" or tostring(v)',
    '  elseif t == "boolean" then return tostring(v)',
    '  else return "null" end',
    'end',
    'function build(state, err, ctx) return enc(NavState.model(state, err, ctx)) end',
    'function call_fn(name, ...) return enc(NavState[name](...)) end'
  ].join("\n");

  // JS value -> Lua value on the stack (null and undefined become nil).
  function push(L, v) {
    if (v === null || v === undefined) { lua.lua_pushnil(L); return; }
    switch (typeof v) {
      case "number": if ((v | 0) === v) lua.lua_pushinteger(L, v); else lua.lua_pushnumber(L, v); return; // small whole numbers stay integers: "Exit 2", not "Exit 2.0" as Lua 5.3 prints a float
      case "boolean": lua.lua_pushboolean(L, v ? 1 : 0); return;
      case "string": lua.lua_pushstring(L, to(v)); return;
    }
    lua.lua_newtable(L);
    if (Array.isArray(v)) {
      v.forEach(function (x, i) { push(L, x); lua.lua_rawseti(L, -2, i + 1); });
    } else {
      Object.keys(v).forEach(function (k) {
        if (v[k] === null || v[k] === undefined) return;
        push(L, v[k]); lua.lua_setfield(L, -2, to(k));
      });
    }
  }

  function Model(navstateSource) {
    var L = lauxlib.luaL_newstate();
    lualib.luaL_openlibs(L);
    lua.lua_pushstring(L, to(navstateSource));
    lua.lua_setglobal(L, to("NAVSTATE_SRC"));
    if (lauxlib.luaL_dostring(L, to(SERIALISE)) !== 0) throw new Error(from(lua.lua_tostring(L, -1)));
    this.L = L;
  }
  // The model for a state the phone sent (or an error text); ctx is what only the display knows (clock...).
  Model.prototype.build = function (state, err, ctx) {
    var L = this.L;
    lua.lua_getglobal(L, to("build"));
    push(L, state); push(L, err); push(L, ctx || {});
    if (lua.lua_pcall(L, 3, 1, 0) !== 0) throw new Error(from(lua.lua_tostring(L, -1)));
    var out = from(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return JSON.parse(out);
  };

  var api = { Model: Model };
  if (typeof module !== "undefined" && module.exports) module.exports = api; else root.VelinModel = api;
})(typeof window !== "undefined" ? window : globalThis);
