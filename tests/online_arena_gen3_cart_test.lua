#!/usr/bin/env luajit
-- Gen 3 sealed-cart arenas: the launcher profile and the live game's profile
-- for the same sealed cart must be equal, and anything that is not that cart
-- (an open cart, another game's cart, an extra gameplay mod, a broken seal)
-- must not get a cart profile.  Runs without an imported ROM: the cartridge
-- tables the fingerprint reads are stubbed, so this checks the plumbing, not
-- real Sapphire data.
package.path = "./?.lua;./?/init.lua;" .. package.path

local T = require("tests.harness")
if not _G.love then _G.love = require("tests.love_stub") end

local files = {}
local memfs = {
  getInfo = function(name) return files[name] and { type = "file" } or nil end,
  read = function(name) return files[name] end,
  write = function(name, body) files[name] = body return true end,
  remove = function(name) files[name] = nil return true end,
  createDirectory = function() return true end,
  getDirectoryItems = function() return {} end,
}
local SaveData = require("src.core.SaveData")
SaveData.portableFs = function() return memfs end

-- a tiny fake cartridge: two species, one move, no held items
local function fakeInputs()
  return {
    stats = { [1] = { hp = 45, attack = 49, defense = 49, speed = 45, spAtk = 65, spDef = 65 },
              [2] = { hp = 60, attack = 62, defense = 63, speed = 60, spAtk = 80, spDef = 80 } },
    types = { [1] = { 12, 3 }, [2] = { 12, 3 } },
    abilities = { [1] = { 65 }, [2] = { 65 } },
    meta = { [1] = {}, [2] = {} },
    moves = { [1] = { power = 40, accuracy = 100, pp = 35, type = 0 } },
    items = {},
    typeChart = { 0, 1, 2 },
    natures = { { 0, 0, 0, 0, 0 } },
    constants = { maxTotalEvs = 510, maxStatEvs = 255, maxFriendship = 255, physical = {} },
  }
end

local CacheFs = require("src.import.CacheFs")
CacheFs.mountVersion = function() return true end
CacheFs.unmountVersion = function() return true end
CacheFs.readActive = function(rel)
  if rel == "data/generated/gba/pokemon/stats.lua" then return "return {}" end
  return nil
end
local Fingerprint = require("src.link.Fingerprint")
Fingerprint.gen3Inputs = function() return fakeInputs() end

local CARTS = {
  hoenn_plus = { id = "hoenn_plus", title = "Hoenn Plus", version = "1.0.0",
    base = "sapphire", seal = "sealed",
    mods = { { id = "new_mons", version = "2.1.0", sha256 = "aa" },
             { id = "hd_sprites", version = "1.0.0", sha256 = "bb" },
             { id = "optional_off", version = "1.0.0", enabled = false, sha256 = "cc" } },
    load_order = { "new_mons", "hd_sprites", "optional_off" } },
  hoenn_open = { id = "hoenn_open", title = "Open", version = "1.0.0",
    base = "sapphire", seal = "open", mods = {}, load_order = {} },
  hoenn_plusplus = { id = "hoenn_plusplus", title = "Sealed+", version = "1.0.0",
    base = "sapphire", seal = "sealed+", mods = {}, load_order = {} },
  kanto_cart = { id = "kanto_cart", title = "Kanto", version = "1.0.0",
    base = "firered", seal = "sealed", mods = {}, load_order = {} },
}
local CartStore = require("src.carts.CartStore")
CartStore.get = function(id)
  local cart = CARTS[id]
  if not cart then return nil, ("cart %q is not installed"):format(tostring(id)) end
  return cart, "hash-" .. id
end

require("src.core.GameVersion").set("sapphire")
local ArenaData = require("src.online.ArenaData")
local ArenaBoot = require("src.online.ArenaBoot")
require("src.online.Trade").gameIsLive = function() return false end

-- cartMods3: enabled pins only, sorted, pinned versions
T.same(ArenaData.cartMods3(CARTS.hoenn_plus), {
  { id = "hd_sprites", version = "1.0.0", affectsLink = true },
  { id = "new_mons", version = "2.1.0", affectsLink = true },
}, "cartMods3 lists the enabled pins, sorted, at their pinned versions")

-- launcher profiles
local vanilla, vWhy = ArenaData.profile("sapphire", "vanilla", nil, { partySize = 6 })
T.check(vanilla ~= nil, "Sapphire still has a vanilla profile: " .. tostring(vWhy))
T.eq(vanilla and vanilla.kind, "vanilla", "vanilla kind")
T.eq(vanilla and vanilla.cart, nil, "a vanilla profile has no cart")

local cart, cWhy = ArenaData.profile("sapphire", "cart", "hoenn_plus", { partySize = 6 })
T.check(cart ~= nil, "a sealed Sapphire cart now has a profile: " .. tostring(cWhy))
T.eq(cart and cart.engine, 3, "engine 3")
T.eq(cart and cart.kind, "cart", "cart kind")
T.eq(cart and cart.cart and cart.cart.id, "hoenn_plus", "names the cart")
T.eq(cart and cart.cart and cart.cart.hash, "hash-hoenn_plus", "carries the cart hash")
T.eq(cart and cart.rulesetId, "g3_single", "default Gen 3 ruleset")
T.neq(cart and cart.fingerprint, vanilla and vanilla.fingerprint,
  "the cart's mods change the fingerprint")
T.check(not ArenaData.equal(cart, vanilla), "a cart room and a vanilla room do not match")

local again = ArenaData.profile("sapphire", "cart", "hoenn_plus", nil, "g3_double")
T.eq(again and again.fingerprint, cart and cart.fingerprint, "the cached cart entry is reused")
T.eq(again and again.rulesetId, "g3_double", "with the asked ruleset")

local none, why = ArenaData.profile("sapphire", "cart", "hoenn_open")
T.eq(none, nil, "an open cart is refused")
T.eq(why, "that cart is not sealed", "and says so")
none, why = ArenaData.profile("sapphire", "cart", "hoenn_plusplus")
T.eq(none, nil, "a sealed+ cart is refused")
T.eq(why, "that cart is not sealed", "and says so")
none, why = ArenaData.profile("sapphire", "cart", "kanto_cart")
T.eq(none, nil, "another game's cart is refused")
T.eq(why, "that cart is for another game", "and says so")
none, why = ArenaData.profile("sapphire", "cart", "missing")
T.eq(none, nil, "a cart that is not installed is refused")
none, why = ArenaData.profile("sapphire", "weird", nil)
T.eq(why, "unknown arena kind", "an unknown kind is refused")

-- live game profiles
local function liveGame(opts)
  local loaded = {}
  for _, m in ipairs(opts.loaded or {}) do
    loaded[#loaded + 1] = { id = m.id, version = m.version, affects_link = m.affects_link }
  end
  return {
    version = "sapphire",
    data = { generation = 3, gen3Inputs = fakeInputs() },
    mods = {
      status = function() return { loaded = loaded } end,
      content = {},
      cartReport = opts.report,
    },
  }
end

local SEALED = { id = "hoenn_plus", seal = "sealed", enforced = true }
local PINNED = { { id = "new_mons", version = "2.1.0", affects_link = true },
                 { id = "hd_sprites", version = "1.0.0", affects_link = true } }

local live, liveWhy = ArenaData.liveProfile3(liveGame({ loaded = PINNED, report = SEALED }))
T.check(live ~= nil, "a running sealed cart has a live profile: " .. tostring(liveWhy))
T.eq(live and live.kind, "cart", "live kind is cart")
T.check(ArenaData.equal(live, cart), "live cart profile equals the launcher's: "
  .. tostring(ArenaData.describeMismatch(live, cart)))

local extra = {}
for _, m in ipairs(PINNED) do extra[#extra + 1] = m end
extra[#extra + 1] = { id = "sneaky_buff", version = "1.0", affects_link = true }
none, why = ArenaData.liveProfile3(liveGame({ loaded = extra, report = SEALED }))
T.eq(none, nil, "a gameplay mod outside the cart blocks the profile")
T.eq(why, "mods", "and says mods")

none, why = ArenaData.liveProfile3(liveGame({ loaded = PINNED,
  report = { id = "hoenn_plus", seal = "sealed", enforced = false } }))
T.eq(why, "mods", "an unenforced cart is just mods")
none, why = ArenaData.liveProfile3(liveGame({ loaded = PINNED,
  report = { id = "hoenn_plus", seal = "sealed", enforced = true, broken = true } }))
T.eq(why, "mods", "a broken seal is just mods")
none, why = ArenaData.liveProfile3(liveGame({ loaded = PINNED,
  report = { id = "hoenn_plus", seal = "sealed", enforced = true, refused = true } }))
T.eq(why, "mods", "a refused cart is just mods")

local plain = ArenaData.liveProfile3(liveGame({ loaded = {} }))
T.check(plain ~= nil and plain.kind == "vanilla", "an unmodded game stays vanilla")
T.check(ArenaData.equal(plain, ArenaData.profile("sapphire", "vanilla", nil, nil)),
  "and still equals the launcher's vanilla profile")

-- the arena boot accepts a Gen 3 cart profile now
local p, pWhy = ArenaBoot.profile({ engine = 3, version = "sapphire", rulesetId = "g3_single",
  kind = "cart", cart = { id = "hoenn_plus", version = "1.0.0", hash = "hash-hoenn_plus" } })
T.check(p ~= nil, "ArenaBoot takes a Gen 3 cart profile: " .. tostring(pWhy))
T.eq(p and p.kind, "cart", "as a cart")
local bad, badWhy = ArenaBoot.profile({ engine = 3, version = "sapphire", rulesetId = "g3_single",
  kind = "cart" })
T.eq(bad, nil, "a Gen 3 cart profile still needs its cart")
T.check(tostring(badWhy):find("cart.id", 1, true) ~= nil, "and says so")

T.finish("online_arena_gen3_cart")
