defmodule ExTTRPGDev.CLI.InstanceSheet do
  @moduledoc """
  The sheet section for a character instantiated from a concept (a
  creature, an NPC): which concept it is, and that concept's descriptive
  metadata, such as a stat block's size, type, traits and actions.

  Rendering is generic, so any system's instantiable concepts show without
  configuration. Each metadata key the library doesn't read becomes:

  - a **detail** (`%{label, value}`) when its value is text, a number, a
    boolean, a list of those, or a table of those (`{climb = 30}` reads
    `"climb 30"`);
  - a **section** (`%{label, items: [%{name, description}]}`) when it's a
    list of tables that each have a `name`, e.g. traits and actions.
    `description` is the entry's `description`, or its other values
    joined when it has none.

  Keys a `character_list` collects (skill proficiencies, languages) are
  left out, since the sheet already lists them. Labels are the key in
  title case (`creature_type` reads "Creature Type"), and both details and
  sections are in key order: concept metadata keeps no authoring order.
  """

  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystem.{InstanceRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  # Bound at compile time, as in RuleSystem.Loader: dialyzer loses
  # MapSet's opaqueness across the module boundary and rejects the value
  # from Vocabulary in MapSet.union/2.
  @structural_metadata_keys MapSet.new(Vocabulary.structural_metadata_keys())

  @doc """
  The concept a character was instantiated from, as `{type_id, id}`: its
  first root decision that selects an instantiable concept. `nil` for a
  character built the usual way.
  """
  def source(%LoadedSystem{concept_metadata: metadata}, %Character{decisions: decisions}) do
    Enum.find_value(decisions, fn
      %Decision{scope: nil, choice: type, selection: id} when is_binary(id) ->
        meta = metadata[{type, id}]
        if meta && InstanceRules.instantiable?(meta), do: {type, id}

      _ ->
        nil
    end)
  end

  @doc """
  The section for the concept a character was instantiated from, or `nil`
  when it wasn't instantiated:

      %{concept_type, concept_type_name, id, name, details, sections}
  """
  def serialize(%LoadedSystem{} = system, %Character{} = character) do
    case source(system, character) do
      nil -> nil
      {type, id} -> serialize_concept(system, type, id)
    end
  end

  defp serialize_concept(system, type, id) do
    meta = system.concept_metadata[{type, id}]
    descriptive = descriptive_metadata(system, meta)

    %{
      concept_type: type,
      concept_type_name:
        Enum.find_value(system.module.concept_types, type, &if(&1.id == type, do: &1.name)),
      id: id,
      name: meta["name"] || id,
      details: render(descriptive, &detail/2),
      sections: render(descriptive, &section/2)
    }
  end

  defp descriptive_metadata(system, meta) do
    skipped =
      system.module.character_lists
      |> MapSet.new(& &1.metadata_key)
      |> MapSet.union(@structural_metadata_keys)

    meta
    |> Enum.reject(fn {key, _value} -> MapSet.member?(skipped, key) end)
    |> Enum.sort()
  end

  defp render(entries, renderer) do
    entries
    |> Enum.map(fn {key, value} -> renderer.(key, value) end)
    |> Enum.reject(&is_nil/1)
  end

  defp detail(key, value) do
    case text(value) do
      nil -> nil
      text -> %{label: label(key), value: text}
    end
  end

  defp section(key, [_ | _] = entries) do
    if Enum.all?(entries, &match?(%{"name" => name} when is_binary(name), &1)),
      do: %{label: label(key), items: Enum.map(entries, &item/1)}
  end

  defp section(_key, _value), do: nil

  defp item(%{"name" => name, "description" => description}) when is_binary(description),
    do: %{name: name, description: description}

  defp item(%{"name" => name} = entry) do
    rest = entry |> Map.delete("name") |> Enum.sort() |> Enum.map(fn {_k, v} -> text(v) end)
    %{name: name, description: rest |> Enum.reject(&is_nil/1) |> Enum.join(", ")}
  end

  defp text(value) when is_binary(value), do: value
  defp text(value) when is_number(value) or is_boolean(value), do: to_string(value)

  defp text(values) when is_list(values) do
    if values != [] and Enum.all?(values, &scalar?/1),
      do: Enum.map_join(values, ", ", &text/1)
  end

  defp text(table) when is_map(table) do
    if map_size(table) > 0 and Enum.all?(table, fn {_k, v} -> scalar?(v) end),
      do: table |> Enum.sort() |> Enum.map_join(", ", fn {k, v} -> "#{k} #{text(v)}" end)
  end

  defp text(_value), do: nil

  defp scalar?(value), do: is_binary(value) or is_number(value) or is_boolean(value)

  defp label(key) do
    key |> String.split("_") |> Enum.map_join(" ", &String.capitalize/1)
  end
end
