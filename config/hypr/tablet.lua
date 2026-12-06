-- Wspólne mapowanie tabletów. Wybór maszyny to jedna linia `desc:<opis>`
-- w gitignorowanym data/tablet-output.dat. Bez wyboru obowiązują ustawienia Hyprlanda.
local path = os.getenv("HOME") .. "/archenemy/data/tablet-output.dat"
local file = io.open(path, "r")
if not file then return end

local selector = file:read("*l") or ""
file:close()
local description = selector:match("^desc:(.+)$")
if not description or not description:find("%S") or description:find('[%c"\\#=]') then return end

local bound_output
local function update_output()
    local output = ""
    for _, monitor in ipairs(hl.get_monitors()) do
        if monitor.description:sub(1, #description) == description then
            -- Dwa pasujące ekrany są nierozróżnialne, więc wróć do całego pulpitu.
            if output ~= "" then
                output = ""
                break
            end
            output = monitor.name
        end
    end

    if output ~= bound_output then
        bound_output = output
        hl.config({ input = { tablet = { output = output } } })
    end
end

-- `input.tablet.output` dostaje aktualną nazwę złącza. Gdy wybrany ekran
-- zniknie, pusty output mapuje cały pulpit do czasu jego powrotu.
update_output()
hl.on("monitor.layout_changed", update_output)
