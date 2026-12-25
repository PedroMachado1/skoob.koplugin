local I18n = require("skoob_i18n")

local _ = I18n._

local POLL_INTERVAL_SECONDS = 0.25
local CLIENT_TIMEOUT_SECONDS = 0.5
local MAX_BODY_BYTES = 8192
local MAX_HEADERS = 50
local MAX_LIFETIME_SECONDS = 300

local LinkLogin = {}
LinkLogin.__index = LinkLogin

local function generateNonce()
    local fh = io.open("/dev/urandom", "rb")
    if fh ~= nil then
        local data = fh:read(16)
        fh:close()
        if type(data) == "string" and #data == 16 then
            local t = {}
            for i = 1, 16 do
                t[i] = string.format("%02x", data:byte(i))
            end
            return table.concat(t)
        end
    end
    math.randomseed(os.time() + math.floor((os.clock() or 0) * 100000))
    local t = {}
    for i = 1, 16 do
        t[i] = string.format("%x", math.random(0, 15))
    end
    return table.concat(t)
end

local function htmlEscape(text)
    return (tostring(text or "")
        :gsub("&", "&amp;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
        :gsub('"', "&quot;"))
end

local function urlDecodeForm(str)
    if type(str) ~= "string" then
        return ""
    end
    return (str:gsub("+", " "):gsub("%%(%x%x)", function(h)
        return string.char(tonumber(h, 16))
    end))
end

function LinkLogin.parseFormLink(body)
    if type(body) ~= "string" or body == "" then
        return nil
    end
    for pair in body:gmatch("[^&]+") do
        local key, val = pair:match("^([^=]+)=(.*)$")
        if key and urlDecodeForm(key) == "link" then
            local decoded = urlDecodeForm(val):gsub("^%s+", ""):gsub("%s+$", "")
            if decoded ~= "" then
                return decoded
            end
        end
    end
    return nil
end

local function buildHtml(body_html)
    return '<!DOCTYPE html><html><head><meta charset="utf-8">'
        .. '<meta name="viewport" content="width=device-width,initial-scale=1">'
        .. '<title>Skoob · KOReader</title>'
        .. '<style>body{font-family:sans-serif;max-width:460px;margin:24px auto;padding:0 16px;color:#111}'
        .. 'h2{margin:0 0 8px}p{color:#444;line-height:1.4}'
        .. 'input,button{width:100%;box-sizing:border-box;font-size:16px;padding:12px;margin-top:10px;border-radius:8px}'
        .. 'input{border:1px solid #999}button{background:#111;color:#fff;border:0;font-weight:bold}</style>'
        .. '</head><body>' .. body_html .. '</body></html>'
end

local function sendHttp(client, status, html)
    local resp = "HTTP/1.1 " .. status .. "\r\n"
        .. "Content-Type: text/html; charset=utf-8\r\n"
        .. "Content-Length: " .. tostring(#html) .. "\r\n"
        .. "Connection: close\r\n\r\n"
        .. html
    pcall(function() client:send(resp) end)
end

local function detectLocalIp(socket_mod)
    local udp = nil
    local ok, ip = pcall(function()
        udp = socket_mod.udp()
        if not udp then
            return nil
        end
        local connected, err_peer = udp:setpeername("1.1.1.1", 80)
        if connected == nil and err_peer ~= nil then
            return nil
        end
        return udp:getsockname()
    end)
    if udp ~= nil then
        pcall(function() udp:close() end)
    end
    if not ok or type(ip) ~= "string" then
        return nil
    end
    if ip == "" or ip == "0.0.0.0" or ip == "127.0.0.1" then
        return nil
    end
    if not ip:match("^%d+%.%d+%.%d+%.%d+$") then
        return nil
    end
    return ip
end

local function detectIsKindle()
    local ok, Device = pcall(require, "device")
    return ok and Device ~= nil and type(Device.isKindle) == "function" and Device:isKindle() or false
end

local function toggleKindleFirewall(exec_fn, action, port, use_state)
    local p = tonumber(port)
    if not p or p < 1 or p > 65535 or p ~= math.floor(p) then
        return false
    end
    local op_in = action == "add" and "-I INPUT" or "-D INPUT"
    local op_out = action == "add" and "-I OUTPUT" or "-D OUTPUT"
    local match_in = use_state and "-m state --state NEW,ESTABLISHED" or "-m conntrack --ctstate NEW,ESTABLISHED"
    local match_out = use_state and "-m state --state ESTABLISHED" or "-m conntrack --ctstate ESTABLISHED"
    local function execOk(ok, rc)
        return ok and (rc == 0 or rc == true or rc == nil)
    end
    local ok1, rc1 = pcall(exec_fn, string.format("iptables %s -p tcp --dport %d %s -j ACCEPT", op_in, p, match_in))
    local ok2, rc2 = pcall(exec_fn, string.format("iptables %s -p tcp --sport %d %s -j ACCEPT", op_out, p, match_out))
    local success = execOk(ok1, rc1) and execOk(ok2, rc2)
    if not success and action == "add" and not use_state then
        pcall(exec_fn, string.format("iptables -D INPUT -p tcp --dport %d %s -j ACCEPT", p, match_in))
        pcall(exec_fn, string.format("iptables -D OUTPUT -p tcp --sport %d %s -j ACCEPT", p, match_out))
        return toggleKindleFirewall(exec_fn, action, p, true)
    end
    if not success then
        local ok_l, logger = pcall(require, "logger")
        if ok_l and logger and logger.warn then
            logger.warn("Skoob: iptables", action, "failed for port", tostring(p), tostring(rc1), tostring(rc2))
        end
    end
    return success, use_state
end

function LinkLogin:new(deps)
    deps = deps or {}
    local is_kindle = deps.is_kindle
    if is_kindle == nil then
        is_kindle = detectIsKindle()
    end
    return setmetatable({
        socket = deps.socket or require("socket"),
        ui_manager = deps.ui_manager or require("ui/uimanager"),
        now = deps.now or os.time,
        exec = deps.exec or os.execute,
        is_kindle = is_kindle == true,
        nonce = deps.nonce or generateNonce(),
        server = nil,
        firewall_port = nil,
        firewall_use_state = false,
        poll_fn = nil,
        on_link = nil,
        on_timeout = nil,
        expires_at = 0,
    }, self)
end

function LinkLogin:stop()
    if self.poll_fn ~= nil then
        pcall(function()
            self.ui_manager:unschedule(self.poll_fn)
        end)
        self.poll_fn = nil
    end
    if self.server ~= nil then
        pcall(function()
            self.server:close()
        end)
        self.server = nil
    end
    if self.firewall_port ~= nil then
        local port = self.firewall_port
        local use_state = self.firewall_use_state
        self.firewall_port = nil
        self.firewall_use_state = false
        toggleKindleFirewall(self.exec, "del", port, use_state)
    end
    self.on_link = nil
    self.on_timeout = nil
end

function LinkLogin:formPage(error_msg)
    local err_html = error_msg and ('<p style="color:#b00"><strong>' .. htmlEscape(error_msg) .. '</strong></p>') or ""
    return buildHtml(
        '<h2>' .. htmlEscape(_("Connect Skoob to KOReader")) .. '</h2>'
        .. '<p>' .. htmlEscape(_("In the Skoob e-mail, press and hold the \"Acessar minha conta\" button, copy its URL/link (do not just click it), and paste it below:")) .. '</p>'
        .. err_html
        .. '<form method="POST" action="/' .. htmlEscape(self.nonce) .. '">'
        .. '<input type="text" name="link" placeholder="https://url1043.skoob.com.br/..." autofocus required>'
        .. '<button type="submit">' .. htmlEscape(_("Connect Kindle")) .. '</button>'
        .. '</form>'
    )
end

function LinkLogin:handleClient(client)
    client:settimeout(CLIENT_TIMEOUT_SECONDS)
    local req_line = client:receive("*l")
    if not req_line then
        client:close()
        return false
    end

    local method, path = req_line:match("^(%u+)%s+([^%s?]+)")
    local content_length = 0
    local header_count = 0
    local is_chunked = false
    while true do
        local line = client:receive("*l")
        if not line or line == "" then
            break
        end
        header_count = header_count + 1
        if header_count > MAX_HEADERS then
            sendHttp(client, "431 Request Header Fields Too Large", buildHtml("<p>Too many headers.</p>"))
            client:close()
            return false
        end
        local len = line:match("^[Cc][Oo][Nn][Tt][Ee][Nn][Tt]%-[Ll][Ee][Nn][Gg][Tt][Hh]:%s*(%d+)%s*$")
        if len then
            content_length = tonumber(len) or 0
        end
        if line:match("^[Tt][Rr][Aa][Nn][Ss][Ff][Ee][Rr]%-[Ee][Nn][Cc][Oo][Dd][Ii][Nn][Gg]:.*chunked") then
            is_chunked = true
        end
    end

    if path ~= ("/" .. self.nonce) then
        sendHttp(client, "404 Not Found", buildHtml("<p>Not found.</p>"))
        client:close()
        return false
    end

    if method == "GET" then
        sendHttp(client, "200 OK", self:formPage())
        client:close()
        return false
    end

    if method ~= "POST" then
        sendHttp(client, "405 Method Not Allowed", buildHtml("<p>Method not allowed.</p>"))
        client:close()
        return false
    end

    if is_chunked or content_length <= 0 or content_length > MAX_BODY_BYTES then
        sendHttp(client, "400 Bad Request", self:formPage(_("Paste a valid link or token.")))
        client:close()
        return false
    end

    local body, _rec_err, partial = client:receive(content_length)
    if body == nil and type(partial) == "string" and partial ~= "" then
        body = partial
    end
    local link = LinkLogin.parseFormLink(body)
    if not link then
        sendHttp(client, "400 Bad Request", self:formPage(_("Paste a valid link or token.")))
        client:close()
        return false
    end

    sendHttp(client, "200 OK", buildHtml(
        '<h2>' .. htmlEscape(_("Link received!")) .. '</h2>'
        .. '<p>' .. htmlEscape(_("You can go back to your e-reader now.")) .. '</p>'
    ))
    client:close()

    local cb = self.on_link
    self:stop()
    if cb then
        cb(link)
    end
    return true
end

function LinkLogin:start(on_link, on_timeout)
    self:stop()

    local ip = detectLocalIp(self.socket)
    if not ip then
        return nil, "no_local_ip"
    end

    local server, bind_err = self.socket.tcp()
    if not server then
        return nil, tostring(bind_err or "tcp_error")
    end

    local ok_bind, err_bind = server:bind("0.0.0.0", 0)
    if not ok_bind then
        pcall(function() server:close() end)
        return nil, tostring(err_bind or "bind_error")
    end

    local ok_listen, err_listen = server:listen(8)
    if not ok_listen then
        pcall(function() server:close() end)
        return nil, tostring(err_listen or "listen_error")
    end

    server:settimeout(0)
    local _host, port = server:getsockname()
    if not port then
        pcall(function() server:close() end)
        return nil, "port_error"
    end

    self.server = server
    if self.is_kindle then
        local _ok_fw, used_state = toggleKindleFirewall(self.exec, "add", port, false)
        self.firewall_port = port
        self.firewall_use_state = used_state == true
    end
    self.on_link = on_link
    self.on_timeout = on_timeout
    self.expires_at = self.now() + MAX_LIFETIME_SECONDS

    local self_ref = self
    self.poll_fn = function()
        if self_ref.server == nil then
            return
        end
        if self_ref.now() >= self_ref.expires_at then
            local timeout_cb = self_ref.on_timeout
            self_ref:stop()
            if timeout_cb then
                timeout_cb()
            end
            return
        end
        local client = self_ref.server:accept()
        if client then
            local ok_h, handled = pcall(self_ref.handleClient, self_ref, client)
            if not ok_h then
                pcall(function() client:close() end)
            elseif handled then
                return
            end
        end
        if self_ref.server ~= nil then
            self_ref.ui_manager:scheduleIn(POLL_INTERVAL_SECONDS, self_ref.poll_fn)
        end
    end
    self.ui_manager:scheduleIn(POLL_INTERVAL_SECONDS, self.poll_fn)

    return "http://" .. ip .. ":" .. tostring(port) .. "/" .. self.nonce, nil
end

return LinkLogin
