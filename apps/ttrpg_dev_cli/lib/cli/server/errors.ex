defmodule ExTTRPGDev.CLI.Server.Errors do
  @moduledoc """
  The single formatting boundary between library error reasons and protocol
  error messages.

  Every domain `{:error, reason}` a handler surfaces must be rendered here so
  the same condition always produces the same message and raw Elixir terms
  never reach the frontend. New library error reasons should get a clause
  here rather than fall through to the inspected-term fallback.
  """

  # --- awards ---

  def message({:unknown_award, id}), do: "unknown award: #{inspect(id)}"

  def message({:value_required, value_type}),
    do:
      "award #{inspect(value_type)} requires an explicit value; use: characters award <slug> #{value_type} <value>"

  def message({:unsupported_value_type, value_type}),
    do: "unsupported award value_type: #{inspect(value_type)}"

  def message(:max_level), do: "character is already at max level"
  def message(:no_level_thresholds), do: "system does not define level XP thresholds"

  # --- level up / class levels ---

  def message(:class_levels_not_enabled),
    do: "this system has no class levels; level up without naming a class"

  def message(:no_class), do: "character has no class to level up"
  def message({:unknown_class, id}), do: "unknown class: #{inspect(id)}"

  def message({:not_multiclassable, id}),
    do: "#{inspect(id)} can't be taken as an additional class"

  def message({:multiclass_prerequisite_not_met, id}),
    do: "multiclass prerequisite for #{inspect(id)} isn't met"

  def message({:invalid_multiclass_prerequisite, id, reason}),
    do: "multiclass prerequisite for #{inspect(id)} failed to evaluate: #{inspect(reason)}"

  def message({:first_level_is_first_class, id}),
    do: "level 1 belongs to the character's first class, not #{inspect(id)}"

  # --- progression choices ---

  def message({:unknown_progression, id}), do: "unknown progression: #{inspect(id)}"

  def message({:no_pending_choice, id}),
    do: "no pending choice for progression: #{inspect(id)}"

  def message({:invalid_selection, selection}),
    do: "#{inspect(selection)} is not available for this character and progression"

  def message(:value_required), do: "value is required for this progression"
  def message(:value_must_be_integer), do: "value must be an integer"
  def message(:missing_effect_target), do: "no effect_target configured"

  def message({:invalid_effect_target, target}),
    do: "invalid effect target: #{inspect(target)}"

  def message({:inventory_error, reason}),
    do: "failed to add to inventory: " <> message(reason)

  # --- building choices answered after creation ---

  def message({:not_a_building_choice, type}),
    do: "#{inspect(type)} is not a character building choice of this system"

  def message({:building_choice_made, type}),
    do: "the character already has a #{type}"

  def message({:instantiated, _type}),
    do: "an instantiated character makes no character building choices"

  def message({:not_a_building_option, type, selection}),
    do: "#{inspect(selection)} is not a #{type} this character can choose"

  # --- preparation / activation ---

  def message({:ineligible_items, ids}), do: "ineligible items: #{Enum.join(ids, ", ")}"

  def message({:exceeds_cap, count, cap}),
    do: "cannot prepare more than #{cap} (given: #{count})"

  def message({:mode_not_prepared, mode}),
    do: "items of this type cannot be manually activated (mode: \"#{mode}\")"

  def message(:no_preparation_class),
    do: "no class with preparation_mode found for this character"

  def message({:not_a_preparation_class, id}),
    do: "#{inspect(id)} is not a class this character prepares through"

  def message({:preparation_class_required, ids}),
    do: "name the class to prepare for: #{Enum.join(ids, ", ")}"

  def message(:no_preparation_cap), do: "class has no preparation cap"

  def message({:unknown_inventory_type, type_id}),
    do: "unknown inventory type: #{inspect(type_id)}"

  def message({:not_a_preparation_type, type_id}),
    do: "inventory type #{inspect(type_id)} does not support preparation"

  # --- inventory items ---

  def message({:not_inventoriable, concept_type}),
    do: "concepts of type #{inspect(concept_type)} cannot be added to inventory"

  def message({:unknown_field, name}), do: "unknown inventory field: #{inspect(name)}"
  def message({:invalid_type, expected}), do: "value must be of type #{expected}"

  def message({:invalid_enum_value, value, allowed}),
    do: "#{inspect(value)} is not one of: #{Enum.join(allowed, ", ")}"

  def message({:below_minimum, value, min}), do: "#{value} is below the minimum of #{min}"
  def message({:above_maximum, value, max}), do: "#{value} is above the maximum of #{max}"

  def message({:no_inventory_item, index}), do: "no inventory item at index #{inspect(index)}"

  def message({:cap_reached, field, cap}),
    do: "#{field} is capped at #{cap}, already reached; unset it on another item first"

  def message({:evaluation_failed, reason}),
    do: "the character can't be evaluated: #{inspect(reason)}"

  def message({:invalid_cap, field, value}),
    do: "the system's cap on #{field} items isn't a whole number: #{inspect(value)}"

  def message({:requirement_not_met, concept_id, field}),
    do: "the character doesn't meet the requirement to set #{field} on #{concept_id}"

  def message({:invalid_requirement, concept_id, field, reason}),
    do:
      "the system's requirement to set #{field} on #{concept_id} didn't evaluate " <>
        "to true or false: #{inspect(reason)}"

  # --- random tables ---

  def message({:unknown_table, id}), do: "unknown table: #{inspect(id)}"

  def message({:unknown_choice, {type, id}, choice_id}),
    do: "#{type}('#{id}') has no choice #{inspect(choice_id)}"

  def message({:concept_not_held, {type, id}}),
    do: "the character doesn't have #{type}('#{id}'), so its choices can't be answered"

  def message({:not_a_table_choice, choice_id}),
    do: "#{inspect(choice_id)} isn't answered from a table; give a selection instead"

  def message({:choice_already_made, choice_id}),
    do: "#{inspect(choice_id)} has already been answered"

  def message({:no_table_entry, table_id, roll}),
    do: "table #{inspect(table_id)} has no entry for a roll of #{inspect(roll)}"

  def message(:custom_text_not_allowed),
    do: "this choice can't be answered with your own text; roll or pick an entry"

  def message(:blank_text), do: "text can't be blank"

  # The answer is the JSON value the client sent (Common.parse_table_answer/1
  # passes on anything it can't read), so it's quoted as JSON.
  def message({:invalid_answer, answer}),
    do: ~s|invalid answer #{as_json(answer)}: expected "roll", {"pick": N} or {"text": "..."}|

  # --- instantiation ---

  def message({:unknown_concept, {type, id}}), do: "unknown concept: #{type}('#{id}')"

  def message({:not_instantiable, {type, id}}),
    do: "#{type}('#{id}') has no fixed_values, so a character can't be instantiated from it"

  def message({:invalid_starting_equipment, errors}),
    do: "invalid starting equipment: #{inspect(Enum.map(errors, & &1.spec))}"

  def message(:invalid_name),
    do: "the name must be text with at least one letter or digit, to make a character slug"

  # --- linked characters ---

  def message({:unknown_link, label}), do: "no character is linked as #{inspect(label)}"

  def message({:link_exists, label}),
    do: "a character is already linked as #{inspect(label)}; unlink it first"

  def message(:blank_link_label), do: "a link label can't be blank"

  def message({:invalid_linked_character_label, path}),
    do: "link label #{inspect(List.last(path))} must be text"

  def message({:linked_character_system_mismatch, path}),
    do: "linked character #{Enum.join(path, " / ")} isn't of the character's rule system"

  # --- resources, events and resource actions ---

  def message({:unknown_resource, id}), do: "unknown resource: #{inspect(id)}"

  def message({:invalid_amount, amount}),
    do: "amount must be a whole number, 0 or more, got: #{as_json(amount)}"

  def message({:insufficient_resource, id, available}),
    do: "not enough #{id}: #{available} left (use --clamp to spend what's there)"

  def message({:invalid_resource_max, id, value}),
    do: "the system's max for #{id} isn't a whole number: #{inspect(value)}"

  def message({:invalid_option, option, value}),
    do: "invalid #{option} option: #{inspect(value)}"

  def message({:invalid_hook_condition, hook, reason}),
    do: "the system's resource hook #{inspect(hook)} didn't evaluate: #{inspect(reason)}"

  def message({:no_temporary_pool, id}), do: "#{id} has no temporary pool"

  def message({:unknown_event, id}), do: "unknown event: #{inspect(id)}"

  def message({:event_requirement_failed, id}),
    do: "the character doesn't meet the requirement to take a #{id}"

  def message({:invalid_event_requirement, id, reason}),
    do: "the system's requirement for #{id} didn't evaluate: #{inspect(reason)}"

  def message({:invalid_recovery_amount, resource_id, event_id, reason}),
    do:
      "the system's amount of #{resource_id} recovered on #{event_id} isn't a whole number " <>
        "or dice: #{inspect(reason)}"

  def message({:unknown_resource_action, id}), do: "unknown action: #{inspect(id)}"

  def message({:not_available_during, id, allowed, nil}),
    do: "#{id} can only be performed during #{Enum.join(allowed, " or ")}"

  def message({:not_available_during, id, allowed, given}),
    do: "#{id} can only be performed during #{Enum.join(allowed, " or ")}, not #{given}"

  def message({:invalid_restore_amount, id, reason}),
    do: "the system's amount #{id} restores isn't a whole number or dice: #{inspect(reason)}"

  def message({:action_unavailable, id}), do: "#{id} isn't available to the character now"

  def message({:invalid_action_condition, id, reason}),
    do: "the system's condition for #{id} didn't evaluate: #{inspect(reason)}"

  def message({:invalid_roll, id, reason}),
    do: "the system's roll for #{id} didn't give dice: #{inspect(reason)}"

  def message({:invalid_outcome_condition, id, n, reason}),
    do: "the system's outcome #{n} of #{id} didn't evaluate: #{inspect(reason)}"

  # --- applied concepts and time ---

  def message({:not_appliable, type}),
    do: "#{type} concepts can't be applied to a character in this system"

  def message({:level_required, {type, id}}),
    do: "#{type}('#{id}') has levels: give --level or --add-levels"

  def message({:conflicting_level_options, {type, id}}),
    do: "give --level or --add-levels for #{type}('#{id}'), not both"

  def message({:not_leveled, {type, id}}),
    do: "#{type}('#{id}') has no levels, so it takes neither --level nor --add-levels"

  def message({:invalid_level, {type, id}, level, levels}),
    do:
      "#{type}('#{id}')'s level must be a whole number from 1 to #{levels}, got: #{as_json(level)}"

  def message({:invalid_add_levels, {type, id}, n, _levels}),
    do:
      "levels to add to #{type}('#{id}') must be a whole number other than 0, got: #{as_json(n)}"

  def message({:invalid_ends_on, {type, id}, {:unknown_event, event}}),
    do: "#{type}('#{id}') can't end on #{inspect(event)}: the system has no such event"

  def message({:invalid_ends_on, {type, id}, {:invalid_entry, entry}}),
    do:
      "#{type}('#{id}') can only end on an event, or after a whole number of at least 1 of one, " <>
        "got: #{as_json(entry)}"

  def message({:invalid_ends_on, {type, id}, {:not_a_list, other}}),
    do: "#{type}('#{id}')'s ends_on must be a list of events, got: #{as_json(other)}"

  def message({:invalid_lasts, {type, id}, {:unknown_time_unit, unit}}),
    do: "#{type}('#{id}') can't last in #{inspect(unit)}: the system has no such time unit"

  def message({:invalid_lasts, {type, id}, :no_time_units}),
    do: "#{type}('#{id}') can't last a time: the system has no time units"

  def message({:invalid_lasts, {type, id}, {:invalid_amount, %{"amount" => amount}}})
      when not (is_integer(amount) and amount >= 1),
      do: "#{type}('#{id}') must last a whole number of at least 1, got: #{as_json(amount)}"

  def message({:invalid_lasts, {type, id}, {:invalid_amount, other}}),
    do: "#{type}('#{id}')'s lasts must be an amount and a unit, got: #{as_json(other)}"

  def message({:duration_too_long, :lasts, max}),
    do: "that's too long to keep: at most #{max} of the system's smallest time unit"

  def message({:duration_too_long, :ends_on, max}),
    do: "an event count that high is too long to keep: at most #{max}"

  def message(:no_time_units), do: "this system has no time units, so time can't pass"
  def message({:unknown_time_unit, unit}), do: "unknown time unit: #{inspect(unit)}"

  # Defensive fallback for reasons not yet given a clause; should stay
  # unreachable for every reason the library documents.
  def message(reason), do: inspect(reason)

  @doc """
  The value of a library `{:ok, value}`, raising with the reason's message
  for `{:error, reason}`. For handler code below the server's rescue
  boundary, which reports the raise as a protocol error, where threading
  the error back up to the handler isn't worth it (rendering a sheet).
  """
  def unwrap!({:ok, value}), do: value
  def unwrap!({:error, reason}), do: raise(message(reason))

  defp as_json(value) do
    case Jason.encode(value) do
      {:ok, json} -> json
      {:error, _reason} -> inspect(value)
    end
  end
end
