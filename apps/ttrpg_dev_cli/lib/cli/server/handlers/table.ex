defmodule ExTTRPGDev.CLI.Server.Handlers.Table do
  @moduledoc """
  Handles the table-play commands (#359):

  - `characters.resources` lists a character's resources and resource
    actions (see `ExTTRPGDev.CLI.ResourcesSheet`).
  - `characters.resources.spend`, `.restore` and `.temp` change one
    resource; `characters.event` triggers an event (a rest) and
    `characters.perform` performs a resource action.
  - `characters.apply` and `characters.remove` apply and remove a
    concept (a condition), and `characters.pass_time` passes time.

  Each command that changes the character saves it and replies with
  `changes`, what it did to the character (see
  `ExTTRPGDev.CLI.TableChanges`). An error reply saved nothing.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.{ResourcesSheet, RollResult, TableChanges}
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystem.{TimeRules, Vocabulary}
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
    case Map.get(msg, "clamp", false) do
      true ->
        spend = &Characters.spend(&1, &2, id, amount, overflow: :clamp)
        change(slug, state, spend, fn _system, result -> %{overflow: result.overflow} end)

      false ->
        spend = &Characters.spend(&1, &2, id, amount)
        change(slug, state, spend, fn _system, _result -> %{overflow: nil} end)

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
    library =
      case command do
        "characters.resources.restore" -> &Characters.restore/4
        "characters.resources.temp" -> &Characters.set_temporary/4
      end

    change(slug, state, &library.(&1, &2, id, amount))
  end

  def handle(%{"command" => "characters.event", "character" => slug, "event" => id}, state) do
    change(slug, state, &Characters.trigger_event(&1, &2, id), fn system, _result ->
      %{event: concept(system, Vocabulary.event_type(), id)}
    end)
  end

  def handle(
        %{"command" => "characters.perform", "character" => slug, "action" => id} = msg,
        state
      ) do
    perform = &Characters.perform(&1, &2, id, during: msg["during"])
    change(slug, state, perform, &%{result: action_result(&1, &2)})
  end

  def handle(
        %{
          "command" => "characters.apply",
          "character" => slug,
          "concept_type" => type,
          "concept_id" => id
        } = msg,
        state
      )
      when is_binary(type) and is_binary(id) do
    options = apply_options(msg)

    change(slug, state, fn system, character ->
      with :ok <- check_duration_size(system, options),
           do: Characters.apply_concept(system, character, type, id, options)
    end)
  end

  def handle(
        %{
          "command" => "characters.remove",
          "character" => slug,
          "concept_type" => type,
          "concept_id" => id
        },
        state
      )
      when is_binary(type) and is_binary(id) do
    change(slug, state, &Characters.remove_concept(&1, &2, type, id))
  end

  def handle(%{"command" => "characters.pass_time", "character" => slug} = msg, state)
      when is_map_key(msg, "amount") and is_map_key(msg, "unit") do
    %{"amount" => amount, "unit" => unit} = msg
    change(slug, state, &Characters.pass_time(&1, &2, amount, unit))
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}

  # apply_concept/5's options, from the request keys given. A key sent
  # as null counts as not given, as a JSON client leaving an optional
  # field empty means: passed on, a null `lasts` would replace the
  # concept's own duration with one that never ends. Other values go to
  # the library as sent, which checks them and refuses with a reason.
  @apply_options %{
    "level" => :level,
    "add_levels" => :add_levels,
    "ends_on" => :ends_on,
    "lasts" => :lasts
  }

  defp apply_options(msg) do
    for {key, option} <- @apply_options, msg[key] != nil, do: {option, msg[key]}
  end

  # Loads the character, makes the change `call` does to it (given the
  # system and the character) and replies with it, `extra` adding what the
  # library's result gives (given the system and the result).
  defp change(slug, state, call, extra \\ fn _system, _result -> %{} end) do
    {system, character} = load!(slug)

    system
    |> call.(character)
    |> reply({system, character}, extra, state)
  end

  # The CLI reads durations back as 64-bit integers: a time left (in the
  # system's base unit) or countdown past that would be saved, then break
  # every sheet and reply that shows it. Malformed values pass here and
  # are refused by the library with its reason.
  @max_readable 9_223_372_036_854_775_807

  defp check_duration_size(system, options) do
    cond do
      lasts_base(system, options[:lasts]) > @max_readable ->
        {:error, {:duration_too_long, :lasts, @max_readable}}

      is_list(options[:ends_on]) and Enum.any?(options[:ends_on], &countdown_too_long?/1) ->
        {:error, {:duration_too_long, :ends_on, @max_readable}}

      true ->
        :ok
    end
  end

  defp lasts_base(system, %{"amount" => amount, "unit" => unit}) when is_integer(amount) do
    case TimeRules.to_base(TimeRules.units(system.concept_metadata), amount, unit) do
      {:ok, base} -> base
      {:error, _} -> 0
    end
  end

  defp lasts_base(_system, _lasts), do: 0

  defp countdown_too_long?(%{"after" => count}) when is_integer(count), do: count > @max_readable
  defp countdown_too_long?(_entry), do: false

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
      |> Map.merge(extra.(system, result))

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
