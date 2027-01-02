defmodule ExTTRPGDev.RuleSystems.ConceptEditing do
  @moduledoc false
  # Implementation of RuleSystems.add_concept/3 and update_concept/4; see
  # the documentation there. Edits go through Editing.edit_system/2, so the system must be
  # modifiable and must still load, and the schema check is the load's.

  alias ExTTRPGDev.RuleSystem.{Source, Vocabulary}
  alias ExTTRPGDev.RuleSystems.Editing

  # The structural keys a form sets. Every other structural key is
  # mechanics (or config the library reads), which this doesn't edit.
  @form_keys ~w(name hidden pc_available)
  @structural_keys Vocabulary.structural_metadata_keys()

  # What's checked without the system is checked first, so a bad name is
  # reported without touching the store. The rest depends on the system
  # (its types, schemas and concepts) and is checked inside the edit,
  # against the source the update is made from.
  def add_concept(slug, type_id, fields) when is_binary(type_id) and is_map(fields) do
    with {:ok, fields} <- given_fields(fields),
         {:ok, fields} <- trim_name(fields),
         {:ok, id} <- concept_id(fields["name"]),
         :ok <- Editing.edit_system(slug, &put_new_concept(&1, type_id, id, fields)) do
      {:ok, id}
    end
  end

  # The name is optional on an update (the ID never changes with it), but
  # a given one is held to add_concept/3's rules. Clearing it is refused:
  # every concept added here has one.
  def update_concept(slug, {_type_id, id} = ref, fields, opts) when is_map(fields) do
    clear = Keyword.get(opts, :clear, [])

    with {:ok, fields} <- given_fields(fields),
         {:ok, fields} <- trim_given_name(fields),
         :ok <- check_clear(clear, fields),
         :ok <- Editing.edit_system(slug, &update_existing(&1, ref, {fields, clear})) do
      {:ok, id}
    end
  end

  defp trim_given_name(%{"name" => _} = fields), do: trim_name(fields)
  defp trim_given_name(fields), do: {:ok, fields}

  defp check_clear(clear, fields) when is_list(clear) do
    cond do
      key = Enum.find(clear, &(not is_binary(&1))) ->
        {:error, {:invalid_concept, {:not_a_string_key, key}}}

      "name" in clear ->
        {:error, {:invalid_concept, {:cannot_clear, "name"}}}

      (both = Enum.sort(Enum.filter(Enum.uniq(clear), &Map.has_key?(fields, &1)))) != [] ->
        {:error, {:invalid_concept, {:cleared_and_set, both}}}

      true ->
        :ok
    end
  end

  defp check_clear(clear, _fields), do: {:error, {:invalid_concept, {:not_a_list, :clear, clear}}}

  # A cleared key is checked as mechanics as a given one is (with no new
  # value), so clearing a node field or a structural key is refused too.
  defp update_existing(%Source{} = source, {type_id, id}, {fields, clear}) do
    cleared = Map.new(clear, &{&1, nil})

    with :ok <- check_declared(source, type_id),
         {:ok, file, current} <- fetch_concept(source, type_id, id),
         :ok <- check_metadata_only(source, type_id, Map.merge(fields, cleared), current) do
      updated = current |> Map.merge(fields) |> Map.drop(clear)
      {^file, map} = List.keyfind(source.concepts, file, 0)

      concepts =
        List.keyreplace(source.concepts, file, 0, {file, put_in_type(map, type_id, id, updated)})

      {:ok, %{source | concepts: concepts}}
    end
  end

  # A concept defined in more than one file is loaded with the last
  # file's metadata, so that's the definition an update changes.
  defp fetch_concept(source, type_id, id) do
    case List.last(defining_files(source, type_id, id)) do
      nil ->
        {:error, {:unknown_concept, {type_id, id}}}

      file ->
        {^file, map} = List.keyfind(source.concepts, file, 0)
        {:ok, file, map[type_id][id]}
    end
  end

  # Keys are stored as TOML, which writes an atom key as a string, so
  # every key, however deep, must already be one. A nil (JSON null) is a
  # setting not given: TOML has no null.
  defp given_fields(fields) do
    case Editing.non_string_key(fields) do
      nil -> {:ok, Editing.drop_nils(fields)}
      key -> {:error, {:invalid_concept, {:not_a_string_key, key}}}
    end
  end

  defp trim_name(%{"name" => name} = fields) when is_binary(name) do
    case String.trim(name) do
      "" -> {:error, {:invalid_concept, {:missing_required_key, "name"}}}
      trimmed -> {:ok, %{fields | "name" => trimmed}}
    end
  end

  defp trim_name(%{"name" => name}),
    do: {:error, {:invalid_concept, {:not_a_string, "name", name}}}

  defp trim_name(_fields), do: {:error, {:invalid_concept, {:missing_required_key, "name"}}}

  defp concept_id(name) do
    case Editing.formula_id(name) do
      {:ok, id} -> {:ok, id}
      {:error, id} -> {:error, {:invalid_concept_id, id}}
    end
  end

  defp put_new_concept(%Source{} = source, type_id, id, fields) do
    with :ok <- check_declared(source, type_id),
         :ok <- check_metadata_only(source, type_id, fields, %{}) do
      if defining_files(source, type_id, id) == [],
        do: {:ok, %{source | concepts: put_concept_file(source.concepts, type_id, id, fields)}},
        else: {:error, {:concept_exists, {type_id, id}}}
    end
  end

  defp check_declared(%Source{module: module}, type_id) do
    if Enum.any?(Map.get(module, "concept_type", []), &(&1["id"] == type_id)),
      do: :ok,
      else: {:error, {:unknown_concept_type, type_id}}
  end

  # A key is mechanics when it's a structural key a form doesn't set, or
  # when, not being a field the type's schema declares, its new or its
  # current value defines a node (a table with "type" or "formula", as
  # the loader reads one). A form key is held to the second rule too: the
  # loader reads a node table under "hidden" as a node, like any other. Undeclared plain values are left to the load,
  # so they're reported with its "unknown field" message.
  defp check_metadata_only(source, type_id, fields, current) do
    declared = source.schemas |> Map.get(type_id, %{}) |> Map.get("fields", %{})

    case Enum.sort(for {key, value} <- fields, mechanics?(key, value, current, declared), do: key) do
      [] -> :ok
      keys -> {:error, {:invalid_concept, {:not_metadata, keys}}}
    end
  end

  defp mechanics?(key, value, current, declared) do
    cond do
      key in @form_keys -> defines_node?(value, current, key)
      MapSet.member?(@structural_keys, key) -> true
      Map.has_key?(declared, key) -> false
      true -> defines_node?(value, current, key)
    end
  end

  defp defines_node?(value, current, key),
    do: node_like?(value) or node_like?(Map.get(current, key))

  defp node_like?(value),
    do: is_map(value) and (Map.has_key?(value, "type") or Map.has_key?(value, "formula"))

  # Every concept file that defines [type_id.id], in load order.
  defp defining_files(%Source{concepts: concepts}, type_id, id) do
    for {file, map} <- concepts, concept_in?(map, type_id, id), do: file
  end

  defp concept_in?(%{} = map, type_id, id) do
    case Map.get(map, type_id) do
      %{} = concepts -> Map.has_key?(concepts, id)
      _other -> false
    end
  end

  # One file per concept, in its type's folder. If a hand-written file
  # already has that path (defining other concepts), the concept is added
  # to it. Paths are compared ignoring case: on a case-insensitive
  # filesystem (macOS's default) concepts/Equipment/Axe.toml is the same
  # file, and writing both would keep only one. Kept in path order, the
  # order Source.read/1 gives.
  defp put_concept_file(concepts, type_id, id, fields) do
    file = Path.join(["concepts", type_id, id <> ".toml"])
    key = String.downcase(file)

    case Enum.find(concepts, fn {name, _map} -> String.downcase(name) == key end) do
      {existing, map} ->
        List.keyreplace(concepts, existing, 0, {existing, put_in_type(map, type_id, id, fields)})

      nil ->
        Enum.sort_by([{file, %{type_id => %{id => fields}}} | concepts], &elem(&1, 0))
    end
  end

  defp put_in_type(map, type_id, id, fields),
    do: Map.update(map, type_id, %{id => fields}, &Map.put(&1, id, fields))
end
