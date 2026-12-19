defmodule ExTTRPGDev.CLI.Server.Handlers.Inventory do
  @moduledoc """
  Handles the `characters.inventory*`, `characters.spells`, and
  `characters.activate` commands: typed inventory management and
  preparation/activation state.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.AppliedConcept
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystem.ActivationRules
  alias ExTTRPGDev.RuleSystem.AppliedRules
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystems

  def handle(%{"command" => "characters.inventory", "character" => slug}, state) do
    character = Characters.load_character!(slug)
    {:ok, %{inventory: Serializer.serialize_inventory(character.inventory)}, state}
  end

  def handle(
        %{
          "command" => "characters.inventory.add",
          "character" => slug,
          "type" => type,
          "id" => id
        } =
          cmd,
        state
      ) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)
    custom_fields = Map.get(cmd, "fields", %{})

    system
    |> Characters.add_item(character, type, id, custom_fields)
    |> reply({system, type, character}, "cannot add item: ", state)
  end

  def handle(
        %{
          "command" => "characters.inventory.set",
          "character" => slug,
          "index" => index,
          "field" => field,
          "value" => value
        },
        state
      ) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    system
    |> Characters.set_item_field(character, index, field, value)
    |> reply({system, item_type(character, index), character}, "cannot set field: ", state)
  end

  def handle(%{"command" => "characters.spells", "character" => slug}, state) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    # Only the first preparation type is returned. Returning multiple types
    # would require a protocol change on both this handler and the Rust
    # PreparationStateResponse struct. dnd_5e_srd has one preparation type
    # ("spell"), so this is sufficient for now.
    # One entry per class the character prepares through (a multiclassed
    # caster has several), `[]` for none.
    result =
      case InventoryRules.preparation_types(system.inventory_rules) do
        [] ->
          {:ok, %{classes: []}}

        [{type_id, _} | _] ->
          with {:ok, states} <- Characters.preparation_state(system, character, type_id),
               do: {:ok, %{classes: Enum.map(states, &format_prep_response(system, &1))}}
      end

    case result do
      {:ok, data} -> {:ok, data, state}
      {:error, reason} -> {:error, Errors.message(reason)}
    end
  end

  def handle(
        %{
          "command" => "characters.activate",
          "character" => slug,
          "verb" => verb,
          "items" => item_ids
        } = cmd,
        state
      ) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    case InventoryRules.type_for_activate_command(system.inventory_rules, verb) do
      nil ->
        {:error, "unknown activate verb: #{inspect(verb)}"}

      {type_id, _config} ->
        system
        |> Characters.activate(character, type_id, item_ids, class: cmd["class"])
        |> reply({system, type_id, character}, "", state)
    end
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}

  # What adding, setting or activating returned, as the handler's reply
  # (`prefix` leads an error message), in the context of the system, the
  # type of the item and the character before the change. A refused activation that applied
  # its `on_refused` consequence changed the character, so it's saved and
  # is ok, with the refusal under `refused`. One whose consequence didn't
  # apply changed nothing, so it's an error, like a refusal without one:
  # an error reply means nothing was saved.
  defp reply({:ok, updated}, _context, _prefix, state) do
    Characters.save_character!(updated, true)
    {:ok, %{inventory: Serializer.serialize_inventory(updated.inventory)}, state}
  end

  defp reply({:refused, updated, reason, :applied}, {system, type_id, before}, _prefix, state) do
    Characters.save_character!(updated, true)

    {:ok,
     %{
       inventory: Serializer.serialize_inventory(updated.inventory),
       refused: refusal(system, {before, updated}, type_id, reason)
     }, state}
  end

  defp reply(
         {:refused, _character, reason, {:not_applied, why}},
         {system, type_id, _before},
         prefix,
         _state
       ) do
    {{consequence, _opts}, _field} = on_refused(system, type_id, reason)

    {:error,
     prefix <> Errors.message(reason) <> "; " <> name(system, consequence) <> not_applied(why)}
  end

  defp reply({:error, reason}, _context, prefix, _state),
    do: {:error, prefix <> Errors.message(reason)}

  # The refused item and the consequence applied, for the client to tell
  # the player ("Naveket refuses: ... Exhaustion applied (now level 2)").
  # A consequence may lower a concept's level or end it (a negative
  # `add_levels`, a lower `level`), so its level is given before and after
  # (`level_before`, `level`), `nil` where the character has no entry.
  # Both are `nil` for a concept without levels, which a consequence can
  # only apply: removing levels from one fails the load.
  defp refusal(system, {before, updated}, type_id, {:requirement_not_met, id, _field} = reason) do
    {{{consequence_type, consequence_id} = consequence, _opts}, field} =
      on_refused(system, type_id, reason)

    %{
      concept_type: type_id,
      concept_id: id,
      name: name(system, {type_id, id}),
      field: field,
      consequence: %{
        concept_type: consequence_type,
        concept_id: consequence_id,
        name: name(system, consequence),
        level_before: level(system, before, consequence),
        level: level(system, updated, consequence)
      }
    }
  end

  defp on_refused(system, type_id, {:requirement_not_met, id, field}) do
    %{on_refused: on_refused} =
      ActivationRules.requirement(system.concept_metadata, {type_id, id}, field)

    {on_refused, field}
  end

  defp level(system, character, {type_id, id} = key) do
    if AppliedRules.levels(system.concept_metadata[key]) do
      Enum.find_value(character.applied_concepts, fn
        %AppliedConcept{type: ^type_id, id: ^id, level: level} -> level
        _ -> nil
      end)
    end
  end

  defp name(system, {_type_id, id} = key),
    do: get_in(system.concept_metadata, [key, "name"]) || id

  defp not_applied(:no_change), do: " had no further effect"
  defp not_applied(why), do: " didn't apply: " <> Errors.message(why)

  # The type of the item at `index`, which only a refusal reads: an index
  # with no item is refused by the library first.
  defp item_type(character, index) when is_integer(index) and index >= 0 do
    case Enum.at(character.inventory, index) do
      %{concept_type: type_id} -> type_id
      nil -> nil
    end
  end

  defp item_type(_character, _index), do: nil

  defp format_prep_response(system, %{
         concept: {_type, id} = concept,
         mode: mode,
         cap: cap,
         eligible: eligible,
         always_prepared: always,
         prepared: prepared
       }) do
    base = %{
      class: id,
      name: name(system, concept),
      preparation_mode: mode,
      eligible_items: eligible,
      prepared_items: prepared,
      always_active: always
    }

    if cap, do: Map.put(base, :cap, cap), else: base
  end
end
