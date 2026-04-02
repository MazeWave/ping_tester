#!/bin/bash

# ============================================================================= #
#                         INTERACTIVE CONFIG MENU                               #
# ----------------------------------------------------------------------------- #
#  TUI for selecting which bonus flags to test.                                #
#  Sourced by unit_tests.sh — do not execute directly.                         #
# ============================================================================= #

CONFIG_FILE="$(dirname "${BASH_SOURCE[0]}")/.test_config"

# Flag definitions: "flag:name:description:root_only"
MENU_FLAGS=(
	"c:count:Stop after sending NUMBER packets:0"
	"d:debug:Set the SO_DEBUG option:0"
	"i:interval:Wait NUMBER seconds between each packet:0"
	"n:numeric:Do not resolve host addresses:0"
	"r:ignore-routing:Send directly to a host on an attached network:0"
	"v:verbose:Verbose output:0"
	"w:timeout:Stop after N seconds:0"
	"W:linger:Number of seconds to wait for response:0"
	"f:flood:Flood ping:1"
	"l:preload:Send NUMBER packets as fast as possible:1"
	"p:pattern:Fill ICMP packet with given pattern (hex):0"
	"q:quiet:Quiet output:0"
	"R:route:Record route:0"
	"s:size:Send NUMBER data octets:0"
	"T:tos:Set type of service (TOS) to NUM:0"
	"V:version:Print program version:0"
)

MENU_COUNT=${#MENU_FLAGS[@]}
declare -a MENU_SELECTED
MENU_CURSOR=0
_MENU_VIS_START=0

# Fallback colors if not already defined by parent script
: "${RESET:=\033[0m}"
: "${GREEN:=\033[0;32m}"
: "${RED:=\033[0;31m}"
: "${BLUE:=\033[0;34m}"
: "${YELLOW:=\033[0;33m}"
: "${MAGENTA:=\033[0;35m}"
: "${CYAN:=\033[0;36m}"
: "${BG_BLUE:=\033[1;37;44m}"
: "${BG_GREEN:=\033[1;37;42m}"
: "${BG_RED:=\033[1;37;41m}"
: "${BG_YELLOW:=\033[1;30;43m}"
: "${BG_MAGENTA:=\033[1;37;45m}"

# -------------------------------- CONFIG I/O ----------------------------------

_load_config()
{
	for ((i = 0; i < MENU_COUNT; i++)); do
		MENU_SELECTED[$i]=0
	done

	[ ! -f "$CONFIG_FILE" ] && return

	while IFS='=' read -r key value; do
		[[ "$key" =~ ^[[:space:]]*# ]] && continue
		[ -z "$key" ] && continue
		for ((i = 0; i < MENU_COUNT; i++)); do
			local flag="${MENU_FLAGS[$i]%%:*}"
			if [ "$key" = "$flag" ]; then
				MENU_SELECTED[$i]="${value:-0}"
				break
			fi
		done
	done < "$CONFIG_FILE"
}

_save_config()
{
	: > "$CONFIG_FILE"
	for ((i = 0; i < MENU_COUNT; i++)); do
		local flag="${MENU_FLAGS[$i]%%:*}"
		printf '%s=%d\n' "$flag" "${MENU_SELECTED[$i]}" >> "$CONFIG_FILE"
	done
}

_export_config()
{
	for ((i = 0; i < MENU_COUNT; i++)); do
		local flag="${MENU_FLAGS[$i]%%:*}"
		eval "FLAG_${flag}=${MENU_SELECTED[$i]}"
		eval "export FLAG_${flag}"
	done
}

# --------------------------------- HELPERS ------------------------------------

is_flag_selected()
{
	local flag="$1"
	eval "[ \"\${FLAG_${flag}:-0}\" -eq 1 ]"
}

any_flag_selected()
{
	for ((i = 0; i < MENU_COUNT; i++)); do
		local flag="${MENU_FLAGS[$i]%%:*}"
		is_flag_selected "$flag" && return 0
	done
	return 1
}

# ----------------------------- TERMINAL MGMT ----------------------------------

_menu_restore()
{
	tput cnorm  2>/dev/null
	tput rmcup  2>/dev/null
	stty echo   2>/dev/null
}

# ---------------------------------- DRAWING -----------------------------------

_draw_menu()
{
	local cols lines
	cols=$(tput cols 2>/dev/null || echo 80)
	lines=$(tput lines 2>/dev/null || echo 24)

	# ---- Mode info ----
	local mode_str mode_color mode_hint
	if [ "${IS_ROOT:-0}" -eq 1 ]; then
		mode_str="ROOT"
		mode_color="${GREEN}"
		mode_hint="Running with root privileges — all tests available"
	else
		mode_str="NON-ROOT"
		mode_color="${YELLOW}"
		mode_hint="sudo ./unit_tests.sh for root-specific tests"
	fi

	# ---- Horizontal rule ----
	local hr=""
	for ((j = 0; j < cols; j++)); do hr+="─"; done

	# ---- Scrolling viewport ----
	local header_lines=18
	local footer_lines=7
	local available=$((lines - header_lines - footer_lines))
	[ "$available" -lt 3 ] && available=3
	[ "$available" -gt "$MENU_COUNT" ] && available=$MENU_COUNT

	# Keep cursor in view
	if [ "$MENU_CURSOR" -lt "$_MENU_VIS_START" ]; then
		_MENU_VIS_START=$MENU_CURSOR
	fi
	if [ "$MENU_CURSOR" -ge $((_MENU_VIS_START + available)) ]; then
		_MENU_VIS_START=$((MENU_CURSOR - available + 1))
	fi
	local vis_end=$((_MENU_VIS_START + available))
	[ "$vis_end" -gt "$MENU_COUNT" ] && vis_end=$MENU_COUNT

	# ---- Draw ----
	tput cup 0 0

	# ASCII art banner
	printf "${CYAN}"
	cat <<'BANNER'
   ________   ________  ________  ________
  ╱        ╲ ╱        ╲╱    ╱   ╲╱        ╲
 ╱         ╱_╱       ╱╱         ╱       __╱
╱       __╱╱         ╱         ╱       ╱ ╱
╲______╱   ╲________╱╲__╱_____╱╲________╱
   ________  ________  ________  ________  ________  ________
  ╱        ╲╱        ╲╱        ╲╱        ╲╱        ╲╱        ╲
 ╱        _╱         ╱        _╱        _╱         ╱         ╱
 ╱       ╱╱        _╱-        ╱╱       ╱╱        _╱        _╱
 ╲______╱ ╲________╱╲________╱ ╲______╱ ╲________╱╲____╱___╱
BANNER
	printf "${RESET}\n"
	printf "${CYAN}%s${RESET}\n" "$hr"

	# Mode
	printf "\n"
	printf "  Mode: ${mode_color}%s${RESET}  ${CYAN}%s${RESET}\n" "$mode_str" "$mode_hint"
	printf "\n"
	printf "  Select bonus flags to test:\n"
	printf "\n"

	# Scroll indicator (top)
	if [ "$_MENU_VIS_START" -gt 0 ]; then
		printf "  ${CYAN}  ▲ %d more above${RESET}\n" "$_MENU_VIS_START"
	fi

	# Flag list
	local desc_max=$((cols - 42))
	[ "$desc_max" -lt 10 ] && desc_max=10

	for ((i = _MENU_VIS_START; i < vis_end; i++)); do
		IFS=':' read -r flag name desc root_only <<< "${MENU_FLAGS[$i]}"

		local desc_trunc="${desc:0:$desc_max}"

		local fmt="  "

		# Cursor
		if [ "$i" -eq "$MENU_CURSOR" ]; then
			fmt+="${CYAN}>${RESET} "
		else
			fmt+="  "
		fi

		# Checkbox
		if [ "${MENU_SELECTED[$i]}" -eq 1 ]; then
			fmt+="[${GREEN}x${RESET}] "
		else
			fmt+="[ ] "
		fi

		# Flag + name + description (highlighted if cursor)
		if [ "$i" -eq "$MENU_CURSOR" ]; then
			fmt+="${CYAN}-%-2s  %-17s  %s${RESET}"
		else
			fmt+="-%-2s  %-17s  %s"
		fi

		# Root tag
		if [ "$root_only" -eq 1 ]; then
			fmt+="  ${MAGENTA}(root)${RESET}"
		fi

		fmt+="\n"
		printf "$fmt" "$flag" "$name" "$desc_trunc"
	done

	# Scroll indicator (bottom)
	local remaining=$((MENU_COUNT - vis_end))
	if [ "$remaining" -gt 0 ]; then
		printf "  ${CYAN}  ▼ %d more below${RESET}\n" "$remaining"
	fi

	# Selected count
	local sel_count=0
	for ((i = 0; i < MENU_COUNT; i++)); do
		[ "${MENU_SELECTED[$i]}" -eq 1 ] && sel_count=$((sel_count + 1))
	done

	printf "\n"
	printf "${CYAN}%s${RESET}\n" "$hr"
	printf "\n"
	local pad=""; [ "$sel_count" -lt 10 ] && pad=" "
	printf "  \033[0;33m%s\033[0m\033[K\n" "Selected: ${pad}${sel_count} / ${MENU_COUNT}"
	printf "\n"

	# ---- Keybind bar (colorful) ----
	printf "  "
	printf "${BG_BLUE} ↑/↓ w/s ${RESET} ${BLUE}Navigate${RESET}    "
	printf "${BG_GREEN} SPACE ${RESET} ${GREEN}Toggle${RESET}    "
	printf "${BG_MAGENTA} ENTER ${RESET} ${MAGENTA}Start tests${RESET}"
	printf "\n"
	printf "  "
	printf "${BG_CYAN} a ${RESET} ${CYAN}Select all${RESET}    "
	printf "${BG_YELLOW} d ${RESET} ${YELLOW}Deselect all${RESET}    "
	printf "${BG_RED} ESC ${RESET} ${RED}Quit${RESET}"
	printf "\n"

	# Clear leftover lines
	tput ed
}

# --------------------------------- MAIN LOOP ----------------------------------

show_config_menu()
{
	_load_config

	# If not a terminal, skip menu and use saved config
	if [ ! -t 0 ] || [ ! -t 1 ]; then
		_export_config
		return 0
	fi

	# Setup terminal
	tput smcup  2>/dev/null
	tput civis  2>/dev/null
	stty -echo  2>/dev/null

	# Clean exit on signals
	trap '_menu_restore; exit 0' INT QUIT

	_draw_menu

	while true; do
		local key=""
		IFS= read -rsn1 key

		# Handle escape sequences
		if [[ "$key" == $'\e' ]]; then
			local seq=""
			read -rsn2 -t 0.1 seq
			if [ -z "$seq" ]; then
				# Pure ESC — quit
				_save_config
				_export_config
				_menu_restore
				trap - INT QUIT
				return 1
			fi
			key+="$seq"
		fi

		case "$key" in
			$'\e[A'|w)    # Up
				MENU_CURSOR=$(( (MENU_CURSOR - 1 + MENU_COUNT) % MENU_COUNT ))
				;;
			$'\e[B'|s)    # Down
				MENU_CURSOR=$(( (MENU_CURSOR + 1) % MENU_COUNT ))
				;;
			" ")          # Space — toggle
				MENU_SELECTED[$MENU_CURSOR]=$(( 1 - MENU_SELECTED[$MENU_CURSOR] ))
				;;
			"")           # Enter — start tests
				_save_config
				_export_config
				_menu_restore
				trap - INT QUIT
				return 0
				;;
			a)            # Select all
				for ((i = 0; i < MENU_COUNT; i++)); do
					MENU_SELECTED[$i]=1
				done
				;;
			d)            # Deselect all
				for ((i = 0; i < MENU_COUNT; i++)); do
					MENU_SELECTED[$i]=0
				done
				;;
		esac

		_draw_menu
	done
}
