# ft_ping tester

A diff-based test suite for the [42 school](https://42.fr) `ft_ping` project. Compares your `ft_ping` and `ft_ping_bonus` output against the **GNU inetutils-2.0** reference `ping`, checking output format, exit codes, and memory safety.

![Bash](https://img.shields.io/badge/Bash-4.0+-4EAA25?logo=gnubash&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-blue)

## Features

- **Automatic reference build** -- Downloads, extracts, and compiles `inetutils-2.0` ping as the reference binary (cached in `deps/`)
- **Interactive config menu** -- TUI to select which bonus flags to test, with saved preferences between runs
- **Three test categories:**
  - **Mandatory** -- Error handling, help flags, SIGINT-based output comparison for `ft_ping`
  - **Bonus** -- Per-flag tests for `ft_ping_bonus` (16 flags supported)
  - **Valgrind** -- Crash detection, memory leak checking, and error analysis
- **Smart normalization** -- Strips dynamic values (TTL, RTT, timestamps) so diffs focus on structural correctness
- **Root & non-root modes** -- Automatically adapts tests based on privileges (DGRAM vs SOCK_RAW)
- **Colorized output** -- Clear PASS/FAIL results with inline diffs on failure

## Requirements

- **Linux** (uses raw/dgram ICMP sockets)
- **Bash** 4.0+
- **Build tools** for inetutils: `gcc`, `make`, `autoconf` (usually pre-installed)
- **curl** or **wget** (to download inetutils)
- **valgrind** (optional, for memory tests)

## Setup

Clone this repo into your `ft_ping` project directory:

```
ft_ping/
├── Makefile
├── src/
├── ...
├── ft_ping          # <- built by `make re`
├── ft_ping_bonus    # <- built by `make bonus`
└── ping_tester/     # <- this repo
    ├── tester.sh
    └── config_menu.sh
```

```bash
cd your_ft_ping_project
git clone git@github.com:MazeWave/ping_tester.git
```

The tester expects `ft_ping` and `ft_ping_bonus` binaries in the parent directory (`../ft_ping`, `../ft_ping_bonus`). It runs `make re` and `make bonus` automatically before testing.

## Usage

```bash
cd ping_tester
./tester.sh
```

Or with root privileges for SOCK_RAW tests:

```bash
sudo ./tester.sh
```

### Config menu

On launch, an interactive menu lets you select which bonus flags to test. Your selection is saved to `.test_config` and restored on the next run.

| Key           | Action       |
|---------------|--------------|
| `Up` / `w`    | Navigate up  |
| `Down` / `s`  | Navigate down|
| `Space`       | Toggle flag  |
| `a`           | Select all   |
| `d`           | Deselect all |
| `Enter`       | Start tests  |
| `Esc`         | Quit         |

## Supported bonus flags

| Flag | Name            | Description                                    | Root only |
|------|-----------------|------------------------------------------------|-----------|
| `-c` | count           | Stop after sending N packets                   | No        |
| `-d` | debug           | Set the SO_DEBUG option                         | No        |
| `-i` | interval        | Wait N seconds between each packet             | No        |
| `-n` | numeric         | Do not resolve host addresses                   | No        |
| `-r` | ignore-routing  | Send directly to a host on an attached network  | No        |
| `-v` | verbose         | Verbose output                                  | No        |
| `-w` | timeout         | Stop after N seconds                            | No        |
| `-W` | linger          | Number of seconds to wait for response          | No        |
| `-f` | flood           | Flood ping                                      | Yes       |
| `-l` | preload         | Send N packets as fast as possible              | Yes       |
| `-p` | pattern         | Fill ICMP packet with given pattern (hex)       | No        |
| `-q` | quiet           | Quiet output                                    | No        |
| `-R` | route           | Record route                                    | No        |
| `-s` | size            | Send N data octets                              | No        |
| `-T` | tos             | Set type of service (TOS) to N                  | No        |
| `-V` | version         | Print program version                           | No        |

## Test types

### Exit code tests
Compares exit codes between the reference and your implementation. Used for error cases (no arguments, unknown host, invalid IP) where message format is expected to differ.

### Count tests (`-c`)
Full output diff with deterministic packet counts. Normalizes dynamic fields (TTL, round-trip time, RTT statistics) and compares the remaining structure line by line.

### SIGINT tests
For mandatory tests without `-c`: pings for a configurable duration (default 4s), sends SIGINT, then compares the header, first reply, and statistics lines using aggressive normalization.

### Valgrind tests
Runs your binary under valgrind with `--leak-check=full --show-leak-kinds=all`. Reports crashes, memory leaks (definitely/indirectly lost), and errors separately.

## Output

Failed tests display:
- The command that was run
- The reference ping output (normalized)
- Your ft_ping output (normalized)
- A color-coded diff (green = reference, red = yours)

The summary at the end breaks results down by category:

```
 SUMMARY

  Mandatory   Total: 9     Pass: 9     Fail: 0
  Bonus       Total: 16    Pass: 15    Fail: 1
  Valgrind    Total: 8     Pass: 8     Fail: 0

 TOTAL  --  Total: 33  |  Pass: 32  |  Fail: 1
```

## Notes

- Failed diffs **do not mean 0/100**. Minor formatting differences (extra info, slightly different wording) are common and acceptable. Use diffs as guidance, not as a strict grade.
- Some hosts (e.g. `42.fr`) use DNS round-robin or Cloudflare anycast and may resolve to different IPs between runs, causing cosmetic false failures.
- The tester runs from any directory -- it `cd`s to its own location automatically.
