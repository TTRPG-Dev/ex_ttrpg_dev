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
  #
  # Every `ExTTRPGDev.Characters` function that changes a character ends
  # in finish/3, the one place a change's follow-up steps run. An
  # operation returns `{:ok, %Change{}}` when kept resources must see its
  # change from a `before` other than the character it was given (an
  # event's, after its usage changes) or with `full` or `run_hooks` set,
  # and `{:ok, character}` otherwise, which finish/3 takes as changed from
  # the character the operation was given.

  alias ExTTRPGDev.Characters.{Character, KeptResources, LapsedGrants}

  @enforce_keys [:before, :after]
  defstruct [:before, :after, full: [], run_hooks: true]

  @type t :: %__MODULE__{
          before: Character.t(),
          after: Character.t(),
          full: [String.t()],
          run_hooks: boolean()
        }

  @doc false
  # Finishes what an operation returned for `before`: records the clamps a
  # Change makes to kept resources (KeptResources.after_change/2), then
  # deletes the answers under grants that stopped holding
  # (LapsedGrants.prune/2). Takes `{:ok, change_or_character}` or
  # `{:ok, change_or_character, extra}` and returns the same shape with the
  # finished character. An error, or a clamp's error, is returned as is.
  def finish({:ok, changed}, system, before) do
    with {:ok, character} <- settle(system, before, changed),
         do: {:ok, LapsedGrants.prune(system, character)}
  end

  def finish({:ok, changed, extra}, system, before) do
    with {:ok, character} <- finish({:ok, changed}, system, before),
         do: {:ok, character, extra}
  end

  def finish(error, _system, _before), do: error

  defp settle(system, _before, %__MODULE__{} = change),
    do: KeptResources.after_change(system, change)

  defp settle(system, before, %Character{} = character),
    do: KeptResources.after_change(system, %__MODULE__{before: before, after: character})
end
