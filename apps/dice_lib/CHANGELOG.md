# Changelog

All notable changes to `dice_lib` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Tracking starts after 0.2.0, the last release made from
TTRPG-Dev/dice_lib before it moved into the ex_ttrpg_dev umbrella.
## [0.4.0] - 2027-01-01

### Fixed

- Drop config_path, since the umbrella has no config (#233)

## [0.3.0] - 2027-01-01

### Added

- DiceLib.Dice, a dice value with notation, totals and arithmetic (#236)


### Changed

- Import dice_lib's history under apps/dice_lib (#233)

- Drop the standalone repo's files the umbrella replaces (#233)


### Documentation

- DiceLib.Parsing has a moduledoc (#233)

- ARCHITECTURE.md describes every module

- README says what dice_lib is


### Fixed

- Rolling zero dice rolls none (#235)

