-- Wspólne mapowanie tabletów. Wybór maszyny to jedna linia `desc:<opis>`
-- w gitignorowanym data/tablet-output.dat. Bez poprawnego wyboru tablet trafia
-- na pierwszy ekran zewnętrzny, a gdy go nie ma — na wbudowany.
local path = os.getenv("HOME") .. "/archenemy/data/tablet-output.dat"
local description
local file = io.open(path, "r")
if file then
    local selector = file:read("*l") or ""
    file:close()
    description = selector:match("^desc:(.+)$")
    -- Zły wybór zgłasza machine-layer-check.sh; tutaj działa wtedy reguła domyślna.
    if description and (not description:find("%S") or description:find('[%c"\\#=]')) then
        description = nil
    end
end

local function is_internal(monitor)
    local connector = monitor.name:match("^([^-]+)")
    return connector == "eDP" or connector == "LVDS" or connector == "DSI"
end

-- „Pierwszy” = najniższe `id` monitora. hl.get_monitors() zwraca ekrany w kolejności
-- podłączenia (po przepięciu ekran trafia na koniec), a Hyprland 0.57 daje złączu jego
-- poprzednie `id` albo najniższe wolne, więc wybór nie zależy od historii przepięć.
local function first_monitor(monitors, internal)
    local best
    for _, monitor in ipairs(monitors) do
        if is_internal(monitor) == internal and (not best or (monitor.id or 0) < (best.id or 0)) then
            best = monitor
        end
    end
    return best and best.name
end

local function selected_output(monitors)
    local output
    for _, monitor in ipairs(monitors) do
        if monitor.description:sub(1, #description) == description then
            -- Dwa pasujące ekrany są nierozróżnialne — wybór nie wskazuje jednego.
            if output then return nil end
            output = monitor.name
        end
    end
    return output
end

local bound_output
local function update_output()
    local monitors = hl.get_monitors()
    local output = description and selected_output(monitors)
        or first_monitor(monitors, false)
        or first_monitor(monitors, true)
        or ""
    if output ~= bound_output then
        bound_output = output
        hl.config({ input = { tablet = { output = output } } })
    end
end

-- `input.tablet.output` dostaje aktualną nazwę złącza, więc przepięcie ekranu
-- na inne złącze nie wymaga zmian lokalnych. Gdy wybrany ekran zniknie albo jest
-- niejednoznaczny, działa reguła domyślna do czasu jego powrotu.
update_output()
hl.on("monitor.layout_changed", update_output)
