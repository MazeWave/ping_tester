#!/bin/bash

# ============================================================================= #
#                              DIFF-BASED PING TESTER                           #
# ----------------------------------------------------------------------------- #
#  Compares ft_ping / ft_ping_bonus output against inetutils-2.0 reference.     #
#  Can be run from any directory.                                               #
#  If executed as root, additional SOCK_RAW tests are included.                 #
# ============================================================================= #

cd "$(dirname "$0")" || exit 1

# -------------------------------- CONFIGURATION --------------------------------

DEPS_DIR="./deps"
INETUTILS_VERSION="2.0"
INETUTILS_DIR="$DEPS_DIR/inetutils-$INETUTILS_VERSION"
INETUTILS_TAR="$DEPS_DIR/inetutils-$INETUTILS_VERSION.tar.gz"
INETUTILS_URL="https://ftp.gnu.org/gnu/inetutils/inetutils-$INETUTILS_VERSION.tar.gz"
PING_BIN=""

FT_PING="../ft_ping"
FT_PING_BONUS="../ft_ping_bonus"

HOST="google.com"
HOST2="42.fr"
LOCALHOST="127.0.0.1"
BAD_HOST="thisdomaindoesnotexist.invalid"
BAD_IP="999.999.999.999"
UNREACHABLE_IP="192.0.2.1"

SIGINT_DURATION=4

IS_ROOT=0
[ "$(id -u)" -eq 0 ] && IS_ROOT=1

REF_RAW=$(mktemp)
FT_RAW=$(mktemp)
REF_NORM=$(mktemp)
FT_NORM=$(mktemp)

PASS=0
FAIL=0
TOTAL=0

# Per-section counters
MAND_PASS=0
MAND_FAIL=0
MAND_TOTAL=0

BONUS_PASS=0
BONUS_FAIL=0
BONUS_TOTAL=0

VG_PASS=0
VG_FAIL=0
VG_TOTAL=0

# ----------------------------------- COLORS ------------------------------------

RESET="\033[0m"
RED="\033[0;31m"
GREEN="\033[0;32m"
BLUE="\033[0;34m"
YELLOW="\033[0;33m"
MAGENTA="\033[0;35m"
CYAN="\033[0;36m"

BG_RED="\033[1;37;41m"
BG_GREEN="\033[1;37;42m"
BG_BLUE="\033[1;37;44m"
BG_YELLOW="\033[1;30;43m"
BG_MAGENTA="\033[1;37;45m"
BG_CYAN="\033[1;37;46m"

COLS=$(tput cols 2>/dev/null || echo 80)

# Print a full-width highlighted line, left-aligned
header()
{
	local text="$1"
	local bg="$2"
	printf "${bg} %-$((COLS - 1))s${RESET}\n" "$text"
}

# ----------------------------- CONFIG MENU SOURCE ------------------------------

source "./config_menu.sh"

# ------------------------------ UTILITY FUNCTIONS ------------------------------

# Light normalization: strip colors, empty lines, and dynamic values that always
# differ between two runs (time, TTL, RTT stats). Used for -c tests where packet
# counts are deterministic and should match exactly.
normalize()
{
	sed -E \
		-e 's/\x1b\[[0-9;]*m//g' \
		-e '/^[[:space:]]*$/d' \
		-e 's/time=[0-9]+(\.[0-9]+)? ms/time=XXXX ms/g' \
		-e 's/ttl=[0-9]+/ttl=XXXX/g' \
		-e 's/-?([0-9]+(\.[0-9]+)?|nan|inf)\/-?([0-9]+(\.[0-9]+)?|nan|inf)\/-?([0-9]+(\.[0-9]+)?|nan|inf)\/-?([0-9]+(\.[0-9]+)?|nan|inf)/XXXX\/XXXX\/XXXX\/XXXX/g' \
		-e 's/time [0-9]+(\.[0-9]+)?ms/time XXXXms/g' \
		-e 's/id 0x[0-9a-fA-F]+ = [0-9]+/id 0xXXXX = XXXX/g'
}

# Aggressive normalization: also strips packet counts, icmp_seq, and packet loss
# percentage. Used for SIGINT tests where packet counts differ due to timing.
normalize_full()
{
	normalize | sed -E \
		-e 's/icmp_seq=[0-9]+/icmp_seq=XXXX/g' \
		-e 's/[0-9]+ packets/XXXX packets/g' \
		-e 's/[0-9]+(\.[0-9]+)?% packet loss/XXXX% packet loss/g'
}

# Keep header (line 1) + first reply (line 2) + statistics (last 3 lines).
# Avoids packet count differences from SIGINT timing.
extract_structure()
{
	local tmp
	tmp=$(mktemp)
	cat > "$tmp"
	head -2 "$tmp"
	tail -3 "$tmp"
	rm -f "$tmp"
}

# Display PASS or FAIL with diff output on failure
# $1: test name, $2: diff result, $3: ft_ping command used
print_result()
{
	local test_name="$1"
	local diff_result="$2"
	local ft_cmd="$3"

	TOTAL=$((TOTAL + 1))
	if [ -z "$diff_result" ]; then
		printf "  ${BG_GREEN} PASS ${RESET}  %s\n" "$test_name"
		PASS=$((PASS + 1))
	else
		printf "  ${BG_RED} FAIL ${RESET}  %s\n" "$test_name"
		printf "    ${CYAN}Command: %s${RESET}\n" "$ft_cmd"
		printf "    ${BG_YELLOW} Reference (ping) ${RESET}\n"
		sed 's/^/    /' "$REF_NORM"
		printf "    ${BG_YELLOW} ft_ping ${RESET}\n"
		sed 's/^/    /' "$FT_NORM"
		printf "    ${BG_YELLOW} Diff ${RESET}\n"
		echo "$diff_result" | sed \
			-e "s/^< .*/\x1b[0;32m&\x1b[0m/" \
			-e "s/^> .*/\x1b[0;31m&\x1b[0m/" \
			-e "s/^---$/\x1b[0;33m&\x1b[0m/" \
			-e 's/^/    /'
		echo ""
		FAIL=$((FAIL + 1))
	fi
}

# ------------------------------- TEST FUNCTIONS --------------------------------

# Compare exit codes only (for error cases where messages will always differ)
# All commands are wrapped in a 5s timeout to prevent hangs (e.g. ping -c 0)
exit_code_test()
{
	local test_name="$1"
	local ref_cmd="$2"
	local ft_cmd="$3"

	TOTAL=$((TOTAL + 1))

	timeout 5s bash -c "$ref_cmd" > /dev/null 2>&1
	local ref_exit=$?
	timeout 5s bash -c "$ft_cmd" > /dev/null 2>&1
	local ft_exit=$?

	[ "$ref_exit" -ne 0 ] && ref_exit=1
	[ "$ft_exit" -ne 0 ] && ft_exit=1

	if [ "$ref_exit" -eq "$ft_exit" ]; then
		printf "  ${BG_GREEN} PASS ${RESET}  %s  (both exit: %d)\n" "$test_name" "$ft_exit"
		PASS=$((PASS + 1))
	else
		printf "  ${BG_RED} FAIL ${RESET}  %s  (ref exit: %d, ft exit: %d)\n" "$test_name" "$ref_exit" "$ft_exit"
		printf "    ${CYAN}Command: %s${RESET}\n" "$ft_cmd"
		FAIL=$((FAIL + 1))
	fi
}

# Full diff using -c (deterministic packet count). Light normalization.
# 30s timeout as safety net in case a process hangs.
count_test()
{
	local test_name="$1"
	local args="$2"
	local ft_binary="${3:-$FT_PING_BONUS}"

	timeout 30s $PING_BIN $args > "$REF_RAW" 2>&1
	timeout 30s $ft_binary $args > "$FT_RAW" 2>&1

	normalize < "$REF_RAW" > "$REF_NORM"
	normalize < "$FT_RAW" > "$FT_NORM"

	local diff_result
	diff_result=$(diff "$REF_NORM" "$FT_NORM")
	print_result "$test_name" "$diff_result" "$ft_binary $args"
}

# Structural diff using SIGINT (for mandatory tests without -c).
# Sends SIGINT after $duration seconds, then compares header + first reply + stats.
sigint_test()
{
	local test_name="$1"
	local args="$2"
	local ft_binary="${3:-$FT_PING}"
	local duration="${4:-$SIGINT_DURATION}"

	timeout --signal=INT "${duration}s" $PING_BIN $args > "$REF_RAW" 2>&1
	timeout --signal=INT "${duration}s" $ft_binary $args > "$FT_RAW" 2>&1

	normalize_full < "$REF_RAW" | extract_structure > "$REF_NORM"
	normalize_full < "$FT_RAW" | extract_structure > "$FT_NORM"

	local diff_result
	diff_result=$(diff "$REF_NORM" "$FT_NORM")
	print_result "$test_name" "$diff_result" "$ft_binary $args"
}

# Run a command under valgrind. Checks for crashes, leaks, and memory errors.
# $1: test name
# $2: wrapper command (e.g. "timeout --signal=INT 4s" or "timeout 30s")
# $3: ft_ping command + args (e.g. "../ft_ping google.com")
valgrind_test()
{
	local test_name="$1"
	local wrapper="$2"
	local ft_cmd="$3"
	local vg_log
	vg_log=$(mktemp)

	TOTAL=$((TOTAL + 1))

	$wrapper valgrind \
		--leak-check=full \
		--show-leak-kinds=all \
		--error-exitcode=42 \
		--log-file="$vg_log" \
		$ft_cmd > /dev/null 2>&1

	local crashed=0
	local leaks=0
	local errors=0

	grep -q "Process terminating with default action of signal" "$vg_log" && crashed=1
	grep -q "definitely lost: [^0]" "$vg_log" && leaks=1
	grep -q "indirectly lost: [^0]" "$vg_log" && leaks=1
	grep "ERROR SUMMARY:" "$vg_log" | grep -qv "0 errors" && errors=1

	if [ "$crashed" -eq 0 ] && [ "$leaks" -eq 0 ] && [ "$errors" -eq 0 ]; then
		printf "  ${BG_GREEN} PASS ${RESET}  %s\n" "$test_name"
		PASS=$((PASS + 1))
	else
		printf "  ${BG_RED} FAIL ${RESET}  %s" "$test_name"
		[ "$crashed" -eq 1 ] && printf " ${BG_RED} CRASH ${RESET}"
		[ "$leaks" -eq 1 ]   && printf " ${BG_YELLOW} LEAK ${RESET}"
		[ "$errors" -eq 1 ]  && printf " ${BG_RED} ERRORS ${RESET}"
		printf "\n"
		printf "    ${CYAN}Command: %s${RESET}\n" "$ft_cmd"
		grep -A3 "Invalid\|definitely lost\|indirectly lost\|ERROR SUMMARY\|Process terminating" "$vg_log" \
			| sed 's/^/    /'
		echo ""
		FAIL=$((FAIL + 1))
	fi

	rm -f "$vg_log"
}

# Cleanup temp files on exit
cleanup()
{
	rm -f "$REF_RAW" "$FT_RAW" "$REF_NORM" "$FT_NORM"
}
trap cleanup EXIT

# ----------------------- BUILD REFERENCE PING (inetutils) ----------------------

# Download, extract, and compile inetutils-2.0 ping as the reference binary.
# Caches everything in deps/ so subsequent runs skip already-done steps.
build_reference_ping()
{
	mkdir -p "$DEPS_DIR"

	# Download
	if [ ! -f "$INETUTILS_TAR" ]; then
		printf "  Downloading inetutils-%s ...\n" "$INETUTILS_VERSION"
		if command -v curl > /dev/null 2>&1; then
			curl -sL -o "$INETUTILS_TAR" "$INETUTILS_URL"
		elif command -v wget > /dev/null 2>&1; then
			wget -q -O "$INETUTILS_TAR" "$INETUTILS_URL"
		else
			printf "  ${BG_RED} ERROR ${RESET} Neither curl nor wget found.\n"
			exit 1
		fi
		if [ ! -f "$INETUTILS_TAR" ]; then
			printf "  ${BG_RED} ERROR ${RESET} Download failed.\n"
			exit 1
		fi
		printf "  ${GREEN}download   OK${RESET}\n"
	fi

	# Extract
	if [ ! -d "$INETUTILS_DIR" ]; then
		printf "  Extracting ...\n"
		tar xzf "$INETUTILS_TAR" -C "$DEPS_DIR"
		printf "  ${GREEN}extract    OK${RESET}\n"
	fi

	# Configure + build
	if [ ! -f "$INETUTILS_DIR/ping/ping" ]; then
		printf "  Configuring & building (this may take a moment) ...\n"
		local build_log
		build_log=$(mktemp)
		if ! (cd "$INETUTILS_DIR" && ./configure > "$build_log" 2>&1 && make -j"$(nproc)" >> "$build_log" 2>&1); then
			printf "  ${BG_RED} ERROR ${RESET} Build failed. Log:\n"
			tail -20 "$build_log" | sed 's/^/  /'
			rm -f "$build_log"
			exit 1
		fi
		rm -f "$build_log"
		printf "  ${GREEN}build      OK${RESET}\n"
	fi

	if [ ! -f "$INETUTILS_DIR/ping/ping" ]; then
		printf "  ${BG_RED} ERROR ${RESET} Reference ping binary not found after build.\n"
		exit 1
	fi

	PING_BIN="$INETUTILS_DIR/ping/ping"
	printf "  ${GREEN}ref ping   OK${RESET}  (%s)\n" "$($PING_BIN --version 2>&1 | head -1)"
}

# ----------------------------------- INFO --------------------------------------

header "Reference: inetutils-2.0 (GNU ping)" "$BG_BLUE"
header "Source:    https://ftp.gnu.org/gnu/inetutils/inetutils-2.0.tar.gz" "$BG_BLUE"
header "Install:   tar xzf inetutils-2.0.tar.gz && cd inetutils-2.0" "$BG_BLUE"
header "           ./configure && make    then use ./ping/ping to test manually" "$BG_BLUE"
echo ""

# -------------------------------- COMPILATION ----------------------------------

header "COMPILATION" "$BG_BLUE"

build_reference_ping

MAKE_OUT=$(mktemp)
if ! make -C .. re > "$MAKE_OUT" 2>&1; then
	printf "  ${BG_RED} ERROR ${RESET} make re FAILED\n"
	sed 's/^/  /' "$MAKE_OUT"
	rm -f "$MAKE_OUT"
	exit 1
fi
printf "  ${GREEN}make re    OK${RESET}\n"

if ! make -C .. bonus > "$MAKE_OUT" 2>&1; then
	printf "  ${BG_RED} ERROR ${RESET} make bonus FAILED\n"
	sed 's/^/  /' "$MAKE_OUT"
	rm -f "$MAKE_OUT"
	exit 1
fi
printf "  ${GREEN}make bonus OK${RESET}\n"
rm -f "$MAKE_OUT"
echo ""

# ----------------------------- CONFIG MENU -------------------------------------

show_config_menu || exit 0

# ------------------------------ NON-ROOT TESTS --------------------------------

if [ "$IS_ROOT" -eq 0 ]; then

	header "MANDATORY TESTS (ft_ping)" "$BG_BLUE"

	printf "${BG_MAGENTA} Error / Help  ${RESET}\n"

	exit_code_test "No arguments" \
		"$PING_BIN" \
		"$FT_PING"

	exit_code_test "Help flag -?" \
		"$PING_BIN -?" \
		"$FT_PING -?"

	exit_code_test "Unknown host" \
		"timeout 5s $PING_BIN $BAD_HOST" \
		"timeout 5s $FT_PING $BAD_HOST"

	exit_code_test "Invalid IP address" \
		"timeout 5s $PING_BIN $BAD_IP" \
		"timeout 5s $FT_PING $BAD_IP"

	printf "${BG_MAGENTA} Ping output (SIGINT after ${SIGINT_DURATION}s)  ${RESET}\n"

	sigint_test "Ping hostname: $HOST" \
		"$HOST"

	sigint_test "Ping IP: $LOCALHOST" \
		"$LOCALHOST"

	sigint_test "Ping verbose: -v $HOST" \
		"-v $HOST"

	sigint_test "Ping verbose unreachable: -v $UNREACHABLE_IP" \
		"-v $UNREACHABLE_IP"

	sigint_test "Ping hostname: $HOST2" \
		"$HOST2"

	# Save mandatory counts
	MAND_PASS=$PASS
	MAND_FAIL=$FAIL
	MAND_TOTAL=$TOTAL

	echo ""

	# ------------------------------ BONUS TESTS ----------------------------------

	if any_flag_selected; then
		header "BONUS TESTS (ft_ping_bonus)" "$BG_BLUE"

		# Always test bonus binary handles no-args when any flag is selected
		printf "${BG_MAGENTA} General  ${RESET}\n"
		exit_code_test "Bonus: no arguments" \
			"$PING_BIN" \
			"$FT_PING_BONUS"

		# -c (count)
		if is_flag_selected c; then
			printf "${BG_MAGENTA} -c (count)  ${RESET}\n"

			count_test "Bonus: -c 3 $HOST" \
				"$HOST -c 3"

			count_test "Bonus: -c 3 $LOCALHOST" \
				"$LOCALHOST -c 3"

			count_test "Bonus: -c 1 $HOST2" \
				"$HOST2 -c 1"
		fi

		# -d (debug)
		if is_flag_selected d; then
			printf "${BG_MAGENTA} -d (debug)  ${RESET}\n"

			count_test "Bonus: -d -c 1 $HOST" \
				"$HOST -d -c 1"
		fi

		# -i (interval)
		if is_flag_selected i; then
			printf "${BG_MAGENTA} -i (interval)  ${RESET}\n"

			exit_code_test "Bonus: -i 0.1 without root" \
				"$PING_BIN $HOST -c 1 -i 0.1" \
				"$FT_PING_BONUS $HOST -c 1 -i 0.1"

			count_test "Bonus: -c 3 -i 0.5 $HOST" \
				"$HOST -c 3 -i 0.5"
		fi

		# -n (numeric)
		if is_flag_selected n; then
			printf "${BG_MAGENTA} -n (numeric)  ${RESET}\n"

			count_test "Bonus: -n -c 1 $HOST" \
				"$HOST -n -c 1"
		fi

		# -r (ignore-routing)
		if is_flag_selected r; then
			printf "${BG_MAGENTA} -r (ignore-routing)  ${RESET}\n"

			count_test "Bonus: -r -c 1 $LOCALHOST" \
				"$LOCALHOST -r -c 1"
		fi

		# -v (verbose)
		if is_flag_selected v; then
			printf "${BG_MAGENTA} -v (verbose)  ${RESET}\n"

			count_test "Bonus: -v -c 3 $HOST" \
				"$HOST -v -c 3"
		fi

		# -w (timeout)
		if is_flag_selected w; then
			printf "${BG_MAGENTA} -w (timeout)  ${RESET}\n"

			count_test "Bonus: -w 3 $HOST" \
				"$HOST -w 3"
		fi

		# -W (linger)
		if is_flag_selected W; then
			printf "${BG_MAGENTA} -W (linger)  ${RESET}\n"

			count_test "Bonus: -W 2 -c 3 $HOST" \
				"$HOST -W 2 -c 3"
		fi

		# -f (flood) — requires root, test error case here
		if is_flag_selected f; then
			printf "${BG_MAGENTA} -f (flood)  ${RESET}\n"

			exit_code_test "Bonus: -f without root" \
				"$PING_BIN $HOST -c 1 -f" \
				"$FT_PING_BONUS $HOST -c 1 -f"
		fi

		# -l (preload) — >3 requires root, test error case here
		if is_flag_selected l; then
			printf "${BG_MAGENTA} -l (preload)  ${RESET}\n"

			count_test "Bonus: -l 3 -c 3 $HOST" \
				"$HOST -l 3 -c 3"
		fi

		# -p (pattern)
		if is_flag_selected p; then
			printf "${BG_MAGENTA} -p (pattern)  ${RESET}\n"

			count_test "Bonus: -p ff -c 1 $HOST" \
				"$HOST -p ff -c 1"
		fi

		# -q (quiet)
		if is_flag_selected q; then
			printf "${BG_MAGENTA} -q (quiet)  ${RESET}\n"

			count_test "Bonus: -q -c 3 $HOST" \
				"$HOST -q -c 3"
		fi

		# -R (route)
		if is_flag_selected R; then
			printf "${BG_MAGENTA} -R (route)  ${RESET}\n"

			count_test "Bonus: -R -c 1 $HOST" \
				"$HOST -R -c 1"
		fi

		# -s (size)
		if is_flag_selected s; then
			printf "${BG_MAGENTA} -s (size)  ${RESET}\n"

			count_test "Bonus: -s 100 -c 1 $HOST" \
				"$HOST -s 100 -c 1"
		fi

		# -T (tos)
		if is_flag_selected T; then
			printf "${BG_MAGENTA} -T (tos)  ${RESET}\n"

			count_test "Bonus: -T 16 -c 1 $HOST" \
				"$HOST -T 16 -c 1"
		fi

		# -V (version)
		if is_flag_selected V; then
			printf "${BG_MAGENTA} -V (version)  ${RESET}\n"

			exit_code_test "Bonus: -V" \
				"$PING_BIN -V" \
				"$FT_PING_BONUS -V"
		fi

		echo ""
	else
		header "BONUS TESTS SKIPPED (none selected)" "$BG_YELLOW"
		echo ""
	fi

	# Save bonus counts
	BONUS_PASS=$((PASS - MAND_PASS))
	BONUS_FAIL=$((FAIL - MAND_FAIL))
	BONUS_TOTAL=$((TOTAL - MAND_TOTAL))

	header "ROOT TESTS SKIPPED (not root)" "$BG_YELLOW"
	printf "  ${CYAN}Hint: sudo ./unit_tests.sh${RESET}\n"
	echo ""

# -------------------------------- ROOT TESTS -----------------------------------

else

	header "NON-ROOT TESTS SKIPPED (running as root)" "$BG_YELLOW"
	echo ""

	header "ROOT TESTS" "$BG_BLUE"

	printf "${BG_MAGENTA} Mandatory (root / SOCK_RAW)  ${RESET}\n"

	sigint_test "Root: ping $HOST" \
		"$HOST"

	sigint_test "Root: ping $LOCALHOST" \
		"$LOCALHOST"

	sigint_test "Root: ping -v $HOST" \
		"-v $HOST"

	sigint_test "Root: ping -v unreachable $UNREACHABLE_IP" \
		"-v $UNREACHABLE_IP"

	# Save mandatory counts
	MAND_PASS=$PASS
	MAND_FAIL=$FAIL
	MAND_TOTAL=$TOTAL

	if any_flag_selected; then
		printf "${BG_MAGENTA} Bonus (root)  ${RESET}\n"

		# -c (count)
		if is_flag_selected c; then
			count_test "Root bonus: -c 3 $HOST" \
				"$HOST -c 3"
		fi

		# -d (debug)
		if is_flag_selected d; then
			count_test "Root bonus: -d -c 1 $HOST" \
				"$HOST -d -c 1"
		fi

		# -i (interval)
		if is_flag_selected i; then
			count_test "Root bonus: -c 5 -i 0.1 $HOST" \
				"$HOST -c 5 -i 0.1"
		fi

		# -n (numeric)
		if is_flag_selected n; then
			count_test "Root bonus: -n -c 1 $HOST" \
				"$HOST -n -c 1"
		fi

		# -r (ignore-routing)
		if is_flag_selected r; then
			count_test "Root bonus: -r -c 1 $LOCALHOST" \
				"$LOCALHOST -r -c 1"
		fi

		# -v (verbose)
		if is_flag_selected v; then
			count_test "Root bonus: -v -c 3 $HOST" \
				"$HOST -v -c 3"
		fi

		# -w (timeout)
		if is_flag_selected w; then
			count_test "Root bonus: -w 3 $HOST" \
				"$HOST -w 3"
		fi

		# -W (linger)
		if is_flag_selected W; then
			count_test "Root bonus: -W 2 -c 3 $HOST" \
				"$HOST -W 2 -c 3"
		fi

		# -f (flood)
		if is_flag_selected f; then
			count_test "Root bonus: -f -c 20 $HOST" \
				"$HOST -f -c 20"
		fi

		# -l (preload)
		if is_flag_selected l; then
			count_test "Root bonus: -l 5 -c 3 $HOST" \
				"$HOST -l 5 -c 3"
		fi

		# -p (pattern)
		if is_flag_selected p; then
			count_test "Root bonus: -p ff -c 1 $HOST" \
				"$HOST -p ff -c 1"
		fi

		# -q (quiet)
		if is_flag_selected q; then
			count_test "Root bonus: -q -c 3 $HOST" \
				"$HOST -q -c 3"
		fi

		# -R (route)
		if is_flag_selected R; then
			count_test "Root bonus: -R -c 1 $HOST" \
				"$HOST -R -c 1"
		fi

		# -s (size)
		if is_flag_selected s; then
			count_test "Root bonus: -s 100 -c 1 $HOST" \
				"$HOST -s 100 -c 1"
		fi

		# -T (tos)
		if is_flag_selected T; then
			count_test "Root bonus: -T 16 -c 1 $HOST" \
				"$HOST -T 16 -c 1"
		fi

		# -V (version)
		if is_flag_selected V; then
			exit_code_test "Root bonus: -V" \
				"$PING_BIN -V" \
				"$FT_PING_BONUS -V"
		fi
	fi

	# Save bonus counts
	BONUS_PASS=$((PASS - MAND_PASS))
	BONUS_FAIL=$((FAIL - MAND_FAIL))
	BONUS_TOTAL=$((TOTAL - MAND_TOTAL))

	echo ""

fi

# ---------------------- VALGRIND TESTS (crashes & leaks) -----------------------

if command -v valgrind > /dev/null 2>&1; then
	header "VALGRIND TESTS (crashes & leaks)" "$BG_BLUE"

	printf "${BG_MAGENTA} Mandatory (ft_ping)  ${RESET}\n"

	valgrind_test "Valgrind: no arguments" \
		"timeout 5s" \
		"$FT_PING"

	valgrind_test "Valgrind: unknown host" \
		"timeout 5s" \
		"$FT_PING $BAD_HOST"

	valgrind_test "Valgrind: ping $HOST (SIGINT)" \
		"timeout --signal=INT ${SIGINT_DURATION}s" \
		"$FT_PING $HOST"

	valgrind_test "Valgrind: ping $LOCALHOST (SIGINT)" \
		"timeout --signal=INT ${SIGINT_DURATION}s" \
		"$FT_PING $LOCALHOST"

	valgrind_test "Valgrind: ping -v $HOST (SIGINT)" \
		"timeout --signal=INT ${SIGINT_DURATION}s" \
		"$FT_PING -v $HOST"

	if any_flag_selected; then
		printf "${BG_MAGENTA} Bonus (ft_ping_bonus)  ${RESET}\n"

		valgrind_test "Valgrind bonus: no arguments" \
			"timeout 5s" \
			"$FT_PING_BONUS"

		if is_flag_selected c; then
			valgrind_test "Valgrind bonus: -c 3 $HOST" \
				"timeout 30s" \
				"$FT_PING_BONUS $HOST -c 3"

			valgrind_test "Valgrind bonus: -c 3 $LOCALHOST" \
				"timeout 30s" \
				"$FT_PING_BONUS $LOCALHOST -c 3"
		fi

		if is_flag_selected i; then
			valgrind_test "Valgrind bonus: -c 3 -i 0.5 $HOST" \
				"timeout 30s" \
				"$FT_PING_BONUS $HOST -c 3 -i 0.5"
		fi

		if [ "$IS_ROOT" -eq 1 ]; then
			printf "${BG_MAGENTA} Root (valgrind)  ${RESET}\n"

			valgrind_test "Valgrind root: ping $HOST (SIGINT)" \
				"timeout --signal=INT ${SIGINT_DURATION}s" \
				"$FT_PING $HOST"

			if is_flag_selected c; then
				valgrind_test "Valgrind root bonus: -c 3 $HOST" \
					"timeout 30s" \
					"$FT_PING_BONUS $HOST -c 3"
			fi

			if is_flag_selected f; then
				valgrind_test "Valgrind root bonus: -f -c 10 $HOST" \
					"timeout 30s" \
					"$FT_PING_BONUS $HOST -f -c 10"
			fi
		fi
	fi

	echo ""
else
	header "VALGRIND TESTS SKIPPED (not installed)" "$BG_YELLOW"
	echo ""
fi

# Save valgrind counts
VG_PASS=$((PASS - MAND_PASS - BONUS_PASS))
VG_FAIL=$((FAIL - MAND_FAIL - BONUS_FAIL))
VG_TOTAL=$((TOTAL - MAND_TOTAL - BONUS_TOTAL))

# ---------------------------------- SUMMARY ------------------------------------

_summary_color()
{
	[ "$2" -eq 0 ] && printf "${BG_GREEN}" || printf "${BG_RED}"
}

echo ""
header "SUMMARY" "$BG_BLUE"
echo ""

# Mandatory line
printf "  $(_summary_color mand "$MAND_FAIL") Mandatory ${RESET}"
printf "  Total: %-4d" "$MAND_TOTAL"
printf "  Pass: ${GREEN}%-4d${RESET}" "$MAND_PASS"
printf "  Fail: ${RED}%-4d${RESET}\n" "$MAND_FAIL"

# Bonus line
if [ "$BONUS_TOTAL" -gt 0 ]; then
	printf "  $(_summary_color bonus "$BONUS_FAIL") Bonus     ${RESET}"
	printf "  Total: %-4d" "$BONUS_TOTAL"
	printf "  Pass: ${GREEN}%-4d${RESET}" "$BONUS_PASS"
	printf "  Fail: ${RED}%-4d${RESET}\n" "$BONUS_FAIL"
else
	printf "  ${BG_YELLOW} Bonus     ${RESET}  (none selected)\n"
fi

# Valgrind line
if [ "$VG_TOTAL" -gt 0 ]; then
	printf "  $(_summary_color vg "$VG_FAIL") Valgrind  ${RESET}"
	printf "  Total: %-4d" "$VG_TOTAL"
	printf "  Pass: ${GREEN}%-4d${RESET}" "$VG_PASS"
	printf "  Fail: ${RED}%-4d${RESET}\n" "$VG_FAIL"
else
	printf "  ${BG_YELLOW} Valgrind  ${RESET}  (skipped)\n"
fi

echo ""

# Overall
if [ "$FAIL" -eq 0 ]; then
	header "TOTAL  --  Total: $TOTAL  |  Pass: $PASS  |  Fail: $FAIL" "$BG_GREEN"
else
	header "TOTAL  --  Total: $TOTAL  |  Pass: $PASS  |  Fail: $FAIL" "$BG_RED"
fi
echo ""
header "NOTE: Failed tests and diffs do not mean 0/100 or invalidate the bonus part." "$BG_BLUE"
header "Most of the time it is slight changes or extra information printed by the" "$BG_BLUE"
header "student for better clarity and error indications. Use the diffs as guidance," "$BG_BLUE"
header "not as a strict pass/fail grade." "$BG_BLUE"
header "Some hosts (e.g. 42.fr) use DNS round-robin / Cloudflare anycast and may" "$BG_BLUE"
header "resolve to different IPs between ft_ping and the reference ping, causing" "$BG_BLUE"
header "false failures. The diff is cosmetic if only the IP address differs." "$BG_BLUE"
