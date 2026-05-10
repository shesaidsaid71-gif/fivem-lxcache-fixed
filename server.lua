-- This file is NOT MEANT to be modified in any way, if you need to interact with it
-- please only use console commands, we absoutely will NOT guarantee any functionality
-- if you modify this file in any way.

local Cache = {
    FSAdded = false,
    FILESERVER = "",
    CDNKEY = "",
    HTTPTIMEOUT = 900,
    DEPLOYED = false
}

local StoppedResources = {}

local API_BASE = GetConvar("lxcache_api_base", "https://api.loclix.network")
local ADHESIVE_KEY = GetConvar("lxcache_adhesive_key", "") -- set this in server.cfg
local POLL_MS = tonumber(GetConvar("lxcache_poll_ms", "300000")) or 300000
local DEFAULT_HTTP_TIMEOUT = tonumber(GetConvar("lxcache_http_timeout", "900")) or 900

local CONFIG_ENDPOINT = API_BASE .. "/api/fivem/self-config"
local PURGE_ENDPOINT = API_BASE .. "/api/fivem/purge"

local JSON_HEADERS = { ["Content-Type"] = "application/json" }

local function ToggleFileServer(state, verbose)
    if state == Cache.FSAdded then
        return
    end

    if state then
        ExecuteCommand(string.format('fileserver_add ".*" "%s"', Cache.FILESERVER))
        SetConvar("adhesive_cdnKey", Cache.CDNKEY)
        SetConvar("sv_httpHandlerConnectionTimeoutSeconds", tostring(Cache.HTTPTIMEOUT))
        if verbose then print("CDN enabled") end
    else
        ExecuteCommand('fileserver_remove ".*"')
        SetConvar("adhesive_cdnKey", "")
        SetConvar("sv_httpHandlerConnectionTimeoutSeconds", "")
        if verbose then print("CDN disabled") end
    end

    Cache.FSAdded = state
end

local function RefreshConfig()
    if ADHESIVE_KEY == nil or ADHESIVE_KEY == "" then
        return
    end

    local body = json.encode({ adhesive_key = ADHESIVE_KEY })

    PerformHttpRequest(CONFIG_ENDPOINT, function(statusCode, responseText, headers)
        if statusCode ~= 200 or not responseText or responseText == "" then
            return
        end

        local ok, response = pcall(json.decode, responseText)
        if not ok or type(response) ~= "table" or not response.cdn_hostname then
            return
        end

        local newFileServer = ("https://%s/files"):format(response.cdn_hostname)
        local newCDNKey = response.adhesive_key or ADHESIVE_KEY
        local newTimeout = tonumber(response.http_timeout) or DEFAULT_HTTP_TIMEOUT

        local livechanges = false

        if Cache.FILESERVER ~= newFileServer then
            livechanges = (Cache.FILESERVER ~= "")
            Cache.FILESERVER = newFileServer
        end

        if Cache.CDNKEY ~= newCDNKey then
            livechanges = (livechanges or Cache.CDNKEY ~= "")
            Cache.CDNKEY = newCDNKey
        end

        Cache.HTTPTIMEOUT = newTimeout
        Cache.DEPLOYED = true

        if livechanges then
            print("CDN config updated; applying to new incoming players.")
            ToggleFileServer(false, false)
            ToggleFileServer(true, false)
            print("CDN config refreshed")
        end

        if Cache.FSAdded ~= Cache.DEPLOYED then
            ToggleFileServer(Cache.DEPLOYED, true)
        end
    end, "POST", body, JSON_HEADERS)
end

local function PurgeAllCache(context)
    if ADHESIVE_KEY == nil or ADHESIVE_KEY == "" then
        print("Cannot purge: lxcache_adhesive_key missing")
        return
    end

    local payload = {
        adhesive_key = ADHESIVE_KEY,
        purge_everything = true
    }

    if context then
        payload.context = context
    end

    PerformHttpRequest(PURGE_ENDPOINT, function(statusCode, responseText, headers)
        if statusCode == 200 then
            print("Cache purged")
            return
        end
        print(("Cache purge failed (HTTP %s)"):format(statusCode))
    end, "POST", json.encode(payload), JSON_HEADERS)
end

Citizen.CreateThread(function()
    while true do
        RefreshConfig()
        Citizen.Wait(POLL_MS)
    end
end)

RegisterCommand("lxcache", function(source, args, rawCommand)
    if source > 0 then return end

    if #args == 0 then
        print("No arguments provided -- use 'help'")
        return
    end

    if args[1] == "help" then
        print("-- LXCache plugin\n" ..
            "-- Command list\n" ..
            "- help: Opens this menu\n" ..
            "- force-purge: Purges this server CDN hostname cache\n" ..
            "- status: Shows if CDN is enabled/disabled")
    elseif args[1] == "status" then
        print(Cache.FSAdded and "CDN is enabled" or "CDN is disabled")
    elseif args[1] == "force-purge" then
        PurgeAllCache("manual")
    else
        print("Unrecognized command -- use 'help'")
    end
end, true)

AddEventHandler("onResourceStop", function(resource)
    StoppedResources[resource] = true
end)

AddEventHandler("onResourceStarting", function(resource)
    if StoppedResources[resource] then
        PurgeAllCache(resource)
        StoppedResources[resource] = nil
    end
end)
