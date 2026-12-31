# ExTTRPGDev

![GitHub watchers](https://img.shields.io/github/watchers/ttrpg-dev/ex_ttrpg_dev?style=social)
![GitHub forks](https://img.shields.io/github/forks/ttrpg-dev/ex_ttrpg_dev?style=social)
![GitHub Repo stars](https://img.shields.io/github/stars/ttrpg-dev/ex_ttrpg_dev?style=social)

[![Hex.pm](https://img.shields.io/hexpm/v/ex_ttrpg_dev)](https://hex.pm/packages/ex_ttrpg_dev)
[![Hex.pm](https://img.shields.io/hexpm/dt/ex_ttrpg_dev)](https://hex.pm/packages/ex_ttrpg_dev)
[![Documentation](https://img.shields.io/badge/documentation-gray)](https://hexdocs.pm/ex_ttrpg_dev)
[![Hex.pm](https://img.shields.io/hexpm/l/ex_ttrpg_dev)](https://github.com/TTRPG-Dev/ex_ttrpg_dev/blob/main/LICENSE)
[![Coverage Status](https://coveralls.io/repos/github/TTRPG-Dev/ex_ttrpg_dev/badge.svg?branch=main)](https://coveralls.io/github/TTRPG-Dev/ex_ttrpg_dev?branch=main)

ExTTRPGDev is a general tabletop role-playing game utility written in Elixir.

## Table of Contents

- [ExTTRPGDev](#exttrpgdev)
  - [Table of Contents](#table-of-contents)
  - [Library Installation](#library-installation)
  - [CLI Installation](#cli-installation)
    - [Linux](#linux)
    - [macOS (Intel)](#macos-intel)
    - [macOS (Apple Silicon)](#macos-apple-silicon)
    - [Windows](#windows)
  - [Usage](#usage)
    - [Rolling dice](#rolling-dice)
    - [Rule systems](#rule-systems)
    - [Characters](#characters)
  - [Development Setup](#development-setup)
  - [Contributing](#contributing)

## Library Installation

ExTTRPGDev is [available in Hex](https://hex.pm/packages/ex_ttrpg_dev), the package can be installed
by adding `ex_ttrpg_dev` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:ex_ttrpg_dev, "~> 0.2.1"}
  ]
end
```

## CLI Installation

Pre-built binaries are available on the [releases page](https://github.com/TTRPG-Dev/ex_ttrpg_dev/releases).

### Linux

```bash
curl -fsSL https://github.com/TTRPG-Dev/ex_ttrpg_dev/releases/latest/download/ttrpg_dev_cli_linux.tar.gz | tar -xz
sudo mv ttrpg-dev /usr/local/bin/
```

### macOS (Intel)

```bash
curl -fsSL https://github.com/TTRPG-Dev/ex_ttrpg_dev/releases/latest/download/ttrpg_dev_cli_macos.tar.gz | tar -xz
sudo mv ttrpg-dev /usr/local/bin/
```

### macOS (Apple Silicon)

```bash
curl -fsSL https://github.com/TTRPG-Dev/ex_ttrpg_dev/releases/latest/download/ttrpg_dev_cli_macos_arm.tar.gz | tar -xz
sudo mv ttrpg-dev /usr/local/bin/
```

### Windows

Download `ttrpg_dev_cli_windows.zip` from the [releases page](https://github.com/TTRPG-Dev/ex_ttrpg_dev/releases), extract it, and add `ttrpg-dev.exe` to your `PATH`.

## Usage

`ttrpg-dev` runs as an interactive shell or as a one-shot command. Every command works the same way in both.

Run with no arguments, it starts the interactive shell, which has tab completion and history:

```
ttrpg-dev
```
```
TTRPG Dev — interactive shell
Type `help` for available commands, `exit` to quit.
ttrpg-dev> _
```

Run with a command, it runs that one command and exits, so it can be used from scripts:

```
$ ttrpg-dev roll 3d6
3d6: [2, 4, 5] = 11
$ echo $?
0

$ ttrpg-dev characters show nobody
Error: Failed to load character nobody: :not_found
$ echo $?
1
```

In one-shot mode:
- the exit status is `0` on success and `1` on any failure (an error from the engine, an unknown command, bad arguments, or a prompt that can't be answered);
- errors go to stderr and everything else to stdout;
- `ttrpg-dev help` and `ttrpg-dev <command> --help` print the same help as the shell.

Commands that ask a question work as usual in a terminal. When stdin or stdout isn't a terminal (input or output piped or redirected, in CI, run from a script), they fail instead of waiting for an answer. The error names the flag that answers the question, or says the command needs a terminal:

```
$ ttrpg-dev characters gen dnd_5e_srd < /dev/null
...character sheet...
Error: no terminal to ask "Save this character?"; pass --save to save it

$ ttrpg-dev systems delete my_homebrew < /dev/null
Error: no terminal to confirm the delete; pass -y to delete without asking

$ ttrpg-dev characters build dnd_5e_srd < /dev/null
Error: `characters build` is interactive and needs a terminal
```

`characters build`, `systems create` and `systems concept-type add` are interactive throughout and need a terminal, as does `characters resolve_choice` when the character has a choice pending (unless given `--random-resolve`).

### Rolling dice

```
ttrpg-dev roll 3d6
# 3d6: [2, 4, 5] = 11

ttrpg-dev roll 2d6,1d10
# 2d6: [3, 6] = 9
# 1d10: [7] = 7
```

### Rule systems

```
ttrpg-dev systems list
ttrpg-dev systems show dnd_5e_srd
# A concept type's fields (its schema) and its concepts
ttrpg-dev systems show dnd_5e_srd --concept-type spell

# Scaffold a new, empty local system (prompts for name, version, publisher,
# family and series), then add concept types and concepts by hand
ttrpg-dev systems create

# Declare a concept type in a local system (prompts for its name and an
# optional display template, e.g. "{{name}} (Cost: {{cost}})"); its ID is
# derived from the name, e.g. "Class Feature" -> class_feature
ttrpg-dev systems concept-type add my_fantasy_system

# Copy a system (bundled or local) into a new, editable local one, named
# "<source name> (copy)". Without a slug, its slug is <system>_copy_1,
# then _copy_2, ...
ttrpg-dev systems copy dnd_5e_srd my_homebrew
ttrpg-dev systems copy dnd_5e_srd

# Delete a local (user-made or copied) system; bundled systems can't be
# deleted, nor can a system that saved characters still use. Asks first;
# -y skips the question
ttrpg-dev systems delete my_homebrew
ttrpg-dev systems delete my_homebrew -y
```

### Characters

```
# Generate a character (prompts to save)
ttrpg-dev characters gen dnd_5e_srd

# Generate and save immediately
ttrpg-dev characters gen dnd_5e_srd --save

# List and inspect saved characters
ttrpg-dev characters list
ttrpg-dev characters show misu_park

# Copy a saved character, e.g. to try out a different build. Without a
# slug, the copy is saved as <slug>_copy_1, _copy_2, ...
ttrpg-dev characters copy misu_park misu_park_alt
ttrpg-dev characters copy misu_park

# Make one of the system's rolls (skill_check, saving_throw,
# weapon_attack, ...) for a character
ttrpg-dev characters roll misu_park skill_check acrobatics
# Acrobatics (Skill Check): 18 (1d20: 14, bonus: +4)

# Damage rolls show each damage type; --critical doubles the dice
ttrpg-dev characters roll misu_park weapon_damage longsword --critical
# Longsword (Weapon Damage): 11 (2d8: 3, 6, bonus: +2)
#   9 slashing (2d8: 3, 6)
#   Critical!
```

### Creatures and linked characters

A creature is a character whose values come from its stat block rather
than rolls. Make one from any concept with fixed values, and its sheet
shows the stat block's details, traits and actions:

```
# Make a wolf (prompts to save); --name names it, --save saves it straight away
ttrpg-dev characters instantiate dnd_5e_srd creature wolf
ttrpg-dev characters instantiate dnd_5e_srd creature wolf --name Grey Fang --save

# Give a character another, e.g. a druid's Wild Shape form or a familiar,
# under a label of your choosing; it's saved with that character
ttrpg-dev characters link misu_park wild_shape creature wolf
ttrpg-dev characters link misu_park familiar creature mastiff --name Biscuit

# Show the linked character's sheet, or remove it
ttrpg-dev characters show misu_park --linked wild_shape
ttrpg-dev characters unlink misu_park wild_shape
```

`systems show dnd_5e_srd --concept-type creature` lists the creatures.

## Development Setup

**Prerequisites**: [asdf](https://asdf-vm.com/) with the `erlang`, `elixir`, and `zig` plugins.

```bash
git clone https://github.com/TTRPG-Dev/ex_ttrpg_dev.git
cd ex_ttrpg_dev
asdf install        # installs Erlang, Elixir, and Zig from .tool-versions
mix deps.get
```

**Run the CLI locally** (no Zig required):

```bash
mix escript
./ttrpg-dev
```

**Build Burrito binaries** (requires Zig):

```bash
./scripts/build_cli.sh
./burrito_out/ttrpg_dev_cli_linux
```

## Contributing

1. Fork the repo and create a branch from `main`
2. Install dependencies: `mix deps.get`
3. Make your changes and add tests
4. Run the test suite: `mix test --umbrella`
5. Run the linter: `mix credo --umbrella`
6. Submit a pull request against `main`
