defmodule ExTTRPGDev.CLI.Server.Handlers.Table do
  @moduledoc """
  Handles the table-play commands (#359):

  - `characters.resources` lists a character's resources and resource
    actions (see `ExTTRPGDev.CLI.ResourcesSheet`).
  - `characters.resources.spend`, `.restore` and `.temp` change one
    resource; `characters.event` triggers an event (a rest) and
    `characters.perform` performs a resource action.

  Each command that changes the character saves it and replies with
  `changes`, what it did to the character (see
  `ExTTRPGDev.CLI.TableChanges`). An error reply saved nothing.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.{ResourcesSheet, RollResult, TableChanges}
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems

  def handle(%{"command" => "characters.resources", "character" => slug}, state) do
    {system, character} = load!(slug)

    {:ok,
     %{
       resources: ResourcesSheet.resources(system, character),
       actions: ResourcesSheet.actions(system, character)
     }, state}
  end

  def handle(
        %{
          "command" => "characters.resources.spend",
          "character" => slug,
          "resource" => id,
          "amount" => amount
        } = msg,
        state
      ) do
    {system, character} = load!(slug)

    case Map.get(msg, "clamp", false) do
      true ->
        system
        |> Characters.spend(character, id, amount, overflow: :clamp)
        |> reply({system, character}, &%{overflow: &1.overflow}, state)

      false ->
        system
        |> Characters.spend(character, id, amount)
        |> reply({system, character}, fn _ -> %{overflow: nil} end, state)

      other ->
        {:error, ~s("clamp" must be true or false, got: #{inspect(other)})}
    end
  end

  # Restoring and setting the temporary pool take the same arguments and
  # return the changed character alone.
  def handle(
        %{"command" => command, "character" => slug, "resource" => id, "amount" => amount},
        state
      )
      when command in ["characters.resources.restore", "characters.resources.temp"] do
    {system, character} = load!(slug)

    change =
      case command do
        "characters.resources.restore" -> &Characters.restore/4
        "characters.resources.temp" -> &Characters.set_temporary/4
      end

    system
    |> change.(character, id, amount)
    |> reply({system, character}, fn _ -> %{} end, state)
  end

  def handle(%{"command" => "characters.event", "character" => slug, "event" => id}, state) do
    {system, character} = load!(slug)

    system
    |> Characters.trigger_event(character, id)
    |> reply(
      {system, character},
      fn _ -> %{event: concept(system, Vocabulary.event_type(), id)} end,
      state
    )
  end

  def handle(
        %{"command" => "characters.perform", "character" => slug, "action" => id} = msg,
        state
      ) do
    {system, character} = load!(slug)

    system
    |> Characters.perform(character, id, during: msg["during"])
    |> reply({system, character}, &%{result: action_result(system, &1)}, state)
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}

  defp load!(slug) do
    character = Characters.load_character!(slug)
    {RuleSystems.load_system_for!(character), character}
  end

  # Saves the changed character and replies with what changed, the
  # character's actions as they now stand (so a client offering an
  # event's actions needn't ask again), and what `extra` makes of the
  # library's result (`%{}` for a call that returns none).
  defp reply({:ok, updated}, context, extra, state),
    do: reply({:ok, updated, %{}}, context, extra, state)

  # The reply is built before the save: building it can raise (an action
  # whose `available_when` doesn't evaluate), and an error reply must mean
  # nothing was saved, or a client retrying would spend twice.
  defp reply({:ok, updated, result}, {system, before}, extra, state) do
    data =
      %{
        changes: TableChanges.between(system, before, updated),
        actions: ResourcesSheet.actions(system, updated)
      }
      |> Map.merge(extra.(result))

    Characters.save_character!(updated, true)
    {:ok, data, state}
  end

  defp reply({:error, reason}, _context, _extra, _state), do: {:error, Errors.message(reason)}

  # An exchange restores (`rolled`, `restored`); a rolled outcome action
  # rolls (`roll`, `total`, the 1-based `outcome` matched or nil, and a
  # made roll's full result).
  defp action_result(system, %{roll: roll, total: total, outcome: outcome} = result) do
    roll_result =
      case result[:roll_result] do
        nil -> nil
        made -> RollResult.serialize(system, made)
      end

    %{kind: "rolled", roll: roll, total: total, outcome: outcome, roll_result: roll_result}
  end

  defp action_result(_system, %{rolled: rolled, restored: restored}),
    do: %{kind: "exchange", rolled: rolled, restored: restored}

  defp concept(system, type, id),
    do: %{id: id, name: get_in(system.concept_metadata, [{type, id}, "name"]) || id}
end
