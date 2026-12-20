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
  #
  # An operation refusing a change can still change the character: a
  # refused activation applies its `on_refused` consequence
  # (Characters.ActivationRequirements). It returns
  # `{:refused, changed, reason, consequence}`, finished the same way;
  # when the follow-up steps fail, the consequence didn't happen, so the
  # character comes back unchanged with `{:not_applied, error}`.

  alias ExTTRPGDev.Characters.{Character, GrantedItems, KeptResources, LapsedGrants}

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
  # (LapsedGrants.prune/2), then adds and removes the items grants give
  # (GrantedItems.sync/2). Like pruning, syncing comes after the clamps: a
  # granted item that moves a kept resource's max isn't clamped for. Takes `{:ok, change_or_character}` or
  # `{:ok, change_or_character, extra}` and returns the same shape with the
  # finished character. An error, or a clamp's error, is returned as is.
  def finish({:ok, changed}, system, before) do
    with {:ok, character} <- settle(system, before, changed),
         do: {:ok, GrantedItems.sync(system, LapsedGrants.prune(system, character))}
  end

  def finish({:ok, changed, extra}, system, before) do
    with {:ok, character} <- finish({:ok, changed}, system, before),
         do: {:ok, character, extra}
  end

  def finish({:refused, changed, reason, :applied}, system, before) do
    case finish({:ok, changed}, system, before) do
      {:ok, character} -> {:refused, character, reason, :applied}
      {:error, error} -> {:refused, before, reason, {:not_applied, error}}
    end
  end

  def finish({:refused, _character, _reason, {:not_applied, _why}} = refused, _system, _before),
    do: refused

  def finish(error, _system, _before), do: error

  defp settle(system, _before, %__MODULE__{} = change),
    do: KeptResources.after_change(system, change)

  defp settle(system, before, %Character{} = character),
    do: KeptResources.after_change(system, %__MODULE__{before: before, after: character})
end
