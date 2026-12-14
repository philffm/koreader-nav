--[[--
Updates of the plugin from GitHub releases. This file only decides things (which release is
newer, which files to fetch, what the checksum is); fetching and installing is in main.lua.
--]]--

local Updater = {}

Updater.API_URL = "https://api.github.com/repos/philffm/velin-nav/releases/latest"
-- Downloads must come from this project's releases; GitHub hands them on to its own storage hosts.
-- The project was called koreader-nav before: releases listed under either name are accepted.
Updater.DOWNLOAD_PREFIX = "https://github.com/philffm/velin-nav/releases/download/"
Updater.DOWNLOAD_PREFIXES = {
    Updater.DOWNLOAD_PREFIX,
    "https://github.com/philffm/koreader-nav/releases/download/",
}
Updater.CHECK_EVERY = 24 * 3600 -- look once a day
Updater.RETRY_AFTER = 3600      -- after a failed look (no internet), try again in an hour

--- "v0.1.2" or "0.1.2" → { 0, 1, 2 }; nil when it isn't a plain version.
function Updater.parseVersion(text)
    local a, b, c = tostring(text or ""):match("^v?(%d+)%.(%d+)%.(%d+)$")
    if not a then return nil end
    return { tonumber(a), tonumber(b), tonumber(c) }
end

--- Is version `a` newer than `b`?
function Updater.newer(a, b)
    local x, y = Updater.parseVersion(a), Updater.parseVersion(b)
    if not x or not y then return false end
    for i = 1, 3 do
        if x[i] ~= y[i] then return x[i] > y[i] end
    end
    return false
end

--- Time for the daily look? `last` is when the last good one was (epoch seconds), or nil.
function Updater.due(last, now)
    return last == nil or now - last >= Updater.CHECK_EVERY or now < last
end

--- What to fetch from GitHub's "latest release" answer: the plugin zip and its checksum file.
-- Returns { version, zip_url, sha_url, notes } or nil when the release has no usable files.
function Updater.pick(release)
    if type(release) ~= "table" or type(release.assets) ~= "table" then return nil end
    if release.draft == true or release.prerelease == true then return nil end
    local zip, sha, version
    for _, asset in ipairs(release.assets) do
        local name, url = tostring(asset.name or ""), tostring(asset.browser_download_url or "")
        local from_here = false
        for _, prefix in ipairs(Updater.DOWNLOAD_PREFIXES) do
            if url:sub(1, #prefix) == prefix then from_here = true end
        end
        if from_here then
            local v = name:match("^ridedisplay%.koplugin%-(%d+%.%d+%.%d+)%.zip$")
            if v then zip, version = url, v end
            if name:match("^ridedisplay%.koplugin%-%d+%.%d+%.%d+%.zip%.sha256$") then sha = sha or { name = name, url = url } end
        end
    end
    if not zip or not sha or sha.name ~= "ridedisplay.koplugin-" .. version .. ".zip.sha256" then return nil end
    local tag = Updater.parseVersion(release.tag_name)
    if tag and table.concat(tag, ".") ~= version then return nil end -- tag and file must agree
    local notes = tostring(release.body or ""):gsub("\r", "")
    local text = {}
    for line in notes:gmatch("[^\n]+") do
        local bullet = line:match("^%s*[%-%*]%s+(.+)$")
        if bullet then text[#text + 1] = bullet:gsub("[`*]", "") end
        if #text == 3 then break end
    end
    return { version = version, zip_url = zip, sha_url = sha.url, notes = table.concat(text, "\n") }
end

--- The checksum in a `.sha256` file ("<64 hex>  file name"): lower case, or nil.
function Updater.checksum(text)
    local hex = tostring(text or ""):match("^%s*(%x+)")
    if hex and #hex == 64 then return hex:lower() end
    return nil
end

--- Text of the "update available" question.
function Updater.question(info, current)
    local text = "Velin " .. info.version .. " is ready. You have " .. current .. "."
    if info.notes and info.notes ~= "" then text = text .. "\n\nNew:\n" .. info.notes end
    return text .. "\n\nNeeds the internet (a few KB). Not while riding."
end

--- A path inside the zip that is safe to write: relative, no "..", under the plugin folder.
function Updater.safePath(path)
    path = tostring(path or "")
    if path:sub(1, 1) == "/" or path:find("%.%.") or path:find("\\") then return nil end
    return path:match("^ridedisplay%.koplugin/(.+)$")
end

return Updater
