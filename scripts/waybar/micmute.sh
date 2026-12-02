#!/usr/bin/env bash
# =============================================
#   archenemy - micmute.sh
#   Ikona mikrofonu w waybarze (moduł custom/micmute, return-type json,
#   2026-11-24). Wcześniej exec był jednolinijkowcem w config.jsonc i
#   wypisywał sam glif — bez klasy CSS nie miał czego przygasić, więc
#   wyciszony mikrofon świecił jak włączony (zgłoszenie właściciela
#   2026-11-24). Teraz klasa "muted" / "unmuted"; kolor przygaszenia
#   daje #custom-micmute.muted w rices/*/waybar/style.css — ten sam co
#   wyłączony Bluetooth, wyciszona głośność i włączone „nie przeszkadzać”
#   (pilnuje tests/waybar-dimmed.sh).
#
#   Stan z "wpctl get-volume @DEFAULT_AUDIO_SOURCE@" ("Volume: 0.40" albo
#   "Volume: 0.40 [MUTED]"). Brak wpctl, błąd albo zawieszony PipeWire
#   (limit 2 s) → "unmuted", jak dawny jednolinijkowiec; kod wyjścia
#   zawsze 0 (niezerowy chowa moduł bez śladu).
#
#   Odświeżanie bez zmian: config ma "interval": 1 i "signal": 9
#   (on-click-right przełącza wyciszenie i woła pkill -RTMIN+9 waybar).
#
#   Kliknięcia (standard paska, decyzja właściciela 2026-12-02): PPM wycisza
#   (komenda w configu, jak dotąd pod LPM), LPM otwiera panel wejścia dźwięku:
#   pavucontrol na zakładce „Input Devices”. `-t 4` = --tab, numeracja od 1:
#   Playback, Recording, Output Devices, Input Devices, Configuration
#   (pavucontrol 6.2: src/pavuapplication.cc, mainwindow.cc selectTab).
#   pavucontrol jest jednoinstancyjny: drugie uruchomienie pokazuje istniejące
#   okno i przełącza zakładkę. Start w osobnej sesji (setsid -f), bo waybar
#   przy przeładowaniu zabija procesy uruchomione z kliknięć (~AModule).
#
#   Użycie: micmute.sh        (woła waybar; jedna linia JSON, kod zawsze 0)
#           micmute.sh open   (LPM; bez pavucontrol nic nie robi, kod 0)
# =============================================

set -uo pipefail

# Przed LC_ALL=C niżej: panel ma dostać język użytkownika, nie locale C.
if [[ "${1:-}" == "open" ]]; then
    command -v pavucontrol >/dev/null 2>&1 || exit 0
    if command -v setsid >/dev/null 2>&1; then
        setsid -f pavucontrol -t 4 </dev/null >/dev/null 2>&1
    else
        pavucontrol -t 4 </dev/null >/dev/null 2>&1 &
    fi
    exit 0
fi

export LC_ALL=C

SOURCE="@DEFAULT_AUDIO_SOURCE@"
GLYPH_MUTED="󰍭"     # U+F036D nf-md-microphone_off
GLYPH_UNMUTED="󰍬"   # U+F036C nf-md-microphone

state=unmuted
if command -v wpctl >/dev/null 2>&1; then
    raw="$(timeout 2 wpctl get-volume "$SOURCE" 2>/dev/null)"
    [[ "$raw" == *"[MUTED]"* ]] && state=muted
fi

if [[ "$state" == muted ]]; then text="$GLYPH_MUTED"; else text="$GLYPH_UNMUTED"; fi
# Same stałe napisy — JSON składany ręcznie.
printf '{"text":"%s","alt":"%s","class":"%s"}\n' "$text" "$state" "$state"
exit 0
