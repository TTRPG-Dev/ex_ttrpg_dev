defmodule ExTTRPGDev.Characters.Change do
  @moduledoc false
  # A change to a character: the character `before` it and `after` it, and
  # how kept resources (`keeps = "current"`) take it:
  #
  # - `full`: resources the change leaves full whatever their max (an
  #   event's full recoveries), refilled against the new max rather than
  #   clamped to it.
  # - `run_hooks`: whether a kept resource the change takes to 0 runs its
  #   on_depleted hooks. False for a change a hook made: the load's cycle
  #   check (ResourceHookRules.check_cycles/1) only knows a hook's spend and
  #   reset, so hooks reached through a hook's apply or remove could call
  #   each other forever.

  alias ExTTRPGDev.Characters.Character

  @enforce_keys [:before, :after]
  defstruct [:before, :after, full: [], run_hooks: true]

  @type t :: %__MODULE__{
          before: Character.t(),
          after: Character.t(),
          full: [String.t()],
          run_hooks: boolean()
        }
end
