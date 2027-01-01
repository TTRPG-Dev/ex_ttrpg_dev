defmodule ExTTRPGDev.RuleSystems.Editing do
  @moduledoc false
  # Implementation of RuleSystems.create_system/1, slug_from_name/1,
  # clone_system/3, update_system/2, add_concept_type/2 and
  # delete_system/1; see the documentation there.

  alias ExTTRPGDev.RuleSystem.{Expression, Graph, Loader, Source, Store}
  alias ExTTRPGDev.RuleSystem.Store.Entry
  alias ExTTRPGDev.RuleSystems
  alias ExTTRPGDev.RuleSystems.{Dependents, Installed}
  alias ExTTRPGDev.Slug

  # The [module] keys create_system/1 accepts. Deliberately not every key
  # module.toml allows: library_requirement would make the system look
  # canonical, and the structural keys (level_node, class_concept_type...)
  # only mean something once there's content, which is authored afterwards.
  @creatable_keys ~w(name slug version publisher family series)
  @default_version "1.0.0"

  def create_system(fields) when is_map(fields) do
    with {:ok, module} <- new_module(fields),
         :ok <- check_slug_free(module["slug"]),
         source = %Source{module: %{"module" => module}},
         :ok <- check_new_loads(source) do
      put_new(source, module["slug"])
    end
  end

  # Keeps exactly the characters ExTTRPGDev.Slug allows (letters, marks
  # and digits in any script), less hyphens, and in the NFC form it
  # requires. Normalizing first means a decomposed "é" (e + combining
  # accent) gives the same slug as a composed one.
  def slug_from_name(name) when is_binary(name) do
    name
    |> String.normalize(:nfc)
    |> String.downcase()
    |> String.replace(~r/[\s-]+/u, "_")
    |> String.replace(~r/[^\p{L}\p{M}\p{N}_]/u, "")
    |> String.replace(~r/_+/, "_")
    |> String.trim("_")
  end

  # Values are trimmed, and nil or blank values dropped, so an optional
  # field left empty is omitted rather than stored as "".
  defp new_module(fields) do
    with :ok <- check_known_keys(fields, @creatable_keys, :invalid_module),
         {:ok, present} <- present_values(fields, :invalid_module),
         {:ok, name} <- fetch_name(present),
         {:ok, slug} <- new_slug(present, name) do
      {:ok,
       present
       |> Map.put("slug", slug)
       |> Map.put_new("version", @default_version)}
    end
  end

  # Both take the tag to wrap their errors in ({tag, reason}), so each
  # caller's errors name what was being validated.
  defp check_known_keys(fields, known_keys, tag) do
    case Enum.find(Map.keys(fields), &(&1 not in known_keys)) do
      nil -> :ok
      key -> {:error, {tag, {:unknown_key, key}}}
    end
  end

  defp present_values(fields, tag) do
    Enum.reduce_while(fields, {:ok, %{}}, fn
      {_key, nil}, acc ->
        {:cont, acc}

      {key, value}, {:ok, acc} when is_binary(value) ->
        case String.trim(value) do
          "" -> {:cont, {:ok, acc}}
          trimmed -> {:cont, {:ok, Map.put(acc, key, trimmed)}}
        end

      {key, value}, _acc ->
        {:halt, {:error, {tag, {:not_a_string, key, value}}}}
    end)
  end

  defp fetch_name(%{"name" => name}), do: {:ok, name}
  defp fetch_name(_), do: {:error, {:invalid_module, {:missing_required_key, "name"}}}

  # A given slug must already be in the form a derived one takes, so every
  # created system's slug is safe as a directory name and in protocol args.
  # The length is checked here, against the limit the store enforces, so
  # an over-long name gets its own error rather than the store's generic
  # {:invalid_slug, slug}, which would suggest the characters are wrong.
  defp new_slug(%{"slug" => slug}, _name), do: check_slug(slug)
  defp new_slug(_present, name), do: check_slug(slug_from_name(name))

  defp check_slug(slug) when not is_binary(slug), do: {:error, {:invalid_slug, slug}}

  defp check_slug(slug) do
    cond do
      slug == "" or slug_from_name(slug) != slug -> {:error, {:invalid_slug, slug}}
      byte_size(slug) > Slug.max_bytes() -> {:error, {:slug_too_long, slug, Slug.max_bytes()}}
      true -> {:ok, slug}
    end
  end

  defp check_new_loads(source) do
    with {:ok, data} <- Loader.load_source(source),
         {:ok, _graph} <- Graph.build(data) do
      :ok
    else
      {:error, reason} -> {:error, {:invalid_module, reason}}
    end
  end

  # The new slug is held to the form create_system/1 requires, so a
  # clone's slug can't be one no created system could have (uppercase,
  # hyphens), and an over-long one gets {:slug_too_long, ...} rather than
  # the store's generic {:invalid_slug, slug}.
  def clone_system(source_slug, new_slug, opts) do
    with {:ok, new_slug} <- check_slug(new_slug),
         {:ok, overrides} <-
           present_values(Map.new(Keyword.take(opts, [:name]), &stringify/1), :invalid_module),
         :ok <- check_slug_free(new_slug),
         {:ok, _entry, source} <- Installed.resolve(source_slug, opts[:version]) do
      put_new(as_clone(source, new_slug, overrides), new_slug)
    end
  end

  defp stringify({key, value}), do: {Atom.to_string(key), value}

  def update_system(slug, update_fun) when is_function(update_fun, 1) do
    edit_system(slug, &apply_update(update_fun, &1))
  end

  # update_system/2 for callers inside the library whose edit can refuse
  # (here and ConceptEditing):
  # edit_fun gets the current source and returns {:ok, updated} or
  # {:error, reason}, which is returned as-is with nothing stored. Checks
  # that depend on the current content belong in edit_fun, so they see
  # the same source the update is made from.
  def edit_system(slug, edit_fun) do
    with {:ok, entry, source} <- Installed.resolve(slug, nil),
         :ok <- check_modifiable(entry),
         {:ok, updated} <- edit_fun.(source),
         :ok <- check_update(source, updated) do
      store_update(entry, updated)
    end
  end

  # The fields add_concept_type/2 accepts. "display_template" is flattened
  # from module.toml's display.template, since that's the only display key;
  # "fields" is the type's schema, stored as schemas/<id>.toml; and
  # "level_field" names one of them, as on a [[concept_type]].
  @concept_type_keys ~w(name display_template level_field fields)

  # The fields are checked before the system is resolved, so a bad name is
  # reported without touching the store. The duplicate check is inside the
  # edit, against the source the update is made from. The schema is
  # checked by the load every update makes, so its errors are the load's.
  def add_concept_type(slug, fields) when is_map(fields) do
    {schema_fields, strings} = Map.pop(fields, "fields")

    with :ok <- check_known_keys(fields, @concept_type_keys, :invalid_concept_type),
         {:ok, schema} <- schema_from_fields(schema_fields),
         {:ok, present} <- present_values(strings, :invalid_concept_type),
         {:ok, name} <- fetch_concept_type_name(present),
         {:ok, id} <- concept_type_id(name),
         :ok <- edit_system(slug, &put_concept_type(&1, id, present, schema)) do
      {:ok, id}
    end
  end

  # An empty schema is written as no file: a type without one has no
  # fields either.
  defp schema_from_fields(nil), do: {:ok, nil}
  defp schema_from_fields(fields) when fields == %{}, do: {:ok, nil}

  defp schema_from_fields(fields) when is_map(fields) do
    case non_string_key(fields) do
      nil -> fields |> drop_nils() |> present_schema()
      key -> {:error, {:invalid_concept_type, {:not_a_string_key, "fields", key}}}
    end
  end

  defp schema_from_fields(other),
    do: {:error, {:invalid_concept_type, {:not_a_table, "fields", other}}}

  # Dropping nils can leave no fields, which is no schema, as above.
  defp present_schema(fields) when fields == %{}, do: {:ok, nil}
  defp present_schema(fields), do: {:ok, %{"fields" => fields}}

  defp fetch_concept_type_name(%{"name" => name}), do: {:ok, name}

  defp fetch_concept_type_name(_),
    do: {:error, {:invalid_concept_type, {:missing_required_key, "name"}}}

  defp concept_type_id(name) do
    case formula_id(name) do
      {:ok, id} -> {:ok, id}
      {:error, id} -> {:error, {:invalid_concept_type_id, id}}
    end
  end

  # An ID derived as a system slug is, but which must also be a formula
  # identifier (Expression.identifier?/1), since types and concepts are
  # referred to as type('concept').field. That rules out non-ASCII
  # letters, which slug_from_name/1 keeps. {:error, id} carries the
  # unusable ID, for the caller to wrap.
  def formula_id(name) do
    id = slug_from_name(name)
    if Expression.identifier?(id), do: {:ok, id}, else: {:error, id}
  end

  defp put_concept_type(%Source{module: module_map} = source, id, present, schema) do
    existing = Map.get(module_map, "concept_type", [])

    if Enum.any?(existing, &(&1["id"] == id)) do
      {:error, {:concept_type_exists, id}}
    else
      {:ok,
       %{
         source
         | module:
             Map.put(module_map, "concept_type", existing ++ [new_concept_type(id, present)]),
           schemas: put_schema(source.schemas, id, schema)
       }}
    end
  end

  # The schema is checked in memory but stored as TOML, which writes an
  # atom key as a string: `:level` would pass the structural-key check
  # (it compares strings) and then fail the next load as "level". So
  # every key, however deep, must already be a string.
  def non_string_key(map) when is_map(map) do
    Enum.find_value(map, fn
      {key, _value} when not is_binary(key) -> key
      {_key, value} -> non_string_key(value)
    end)
  end

  def non_string_key(list) when is_list(list), do: Enum.find_value(list, &non_string_key/1)
  def non_string_key(_value), do: nil

  # A nil setting (JSON null) is one not given, as for name and display
  # template: TOML has no null, so it can't be stored. A nil type is then
  # reported as a missing type by the load check.
  def drop_nils(map) when is_map(map) do
    for {key, value} <- map, value != nil, into: %{}, do: {key, drop_nils(value)}
  end

  def drop_nils(list) when is_list(list),
    do: for(value <- list, value != nil, do: drop_nils(value))

  def drop_nils(value), do: value

  defp put_schema(schemas, _id, nil), do: schemas
  defp put_schema(schemas, id, schema), do: Map.put(schemas, id, schema)

  defp new_concept_type(id, present) do
    %{"id" => id, "name" => present["name"]}
    |> put_present("level_field", present["level_field"])
    |> put_present(
      "display",
      present["display_template"] && %{"template" => present["display_template"]}
    )
  end

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)

  # Deliberately doesn't go through Installed.resolve/2: that seeds an
  # uninstalled bundled slug, and deleting must never install anything.
  def delete_system(slug) do
    store = Store.adapter()

    with {:ok, entries} <- store.list_entries(),
         {:ok, owned} <- deletable_entries(entries, slug),
         :ok <- check_no_dependents(slug, owned) do
      delete_entries(store, owned)
    end
  end

  # Every installed entry for the slug must be modifiable; a slug with no
  # entries is refused if it's bundled (it would be seeded on next load or
  # sync, so there's nothing a delete could achieve) and unknown otherwise.
  defp deletable_entries(entries, slug) do
    case Enum.filter(entries, &(&1.slug == slug)) do
      [] ->
        uninstalled_error(slug)

      owned ->
        if Enum.all?(owned, & &1.is_modifiable), do: {:ok, owned}, else: {:error, :not_modifiable}
    end
  end

  defp uninstalled_error(slug) do
    with {:ok, bundled} <- RuleSystems.fetch_bundled_systems() do
      if slug in bundled, do: {:error, :not_modifiable}, else: {:error, {:not_configured, slug}}
    end
  end

  defp check_no_dependents(slug, entries) do
    case Dependents.find_any_version(slug, Enum.map(entries, & &1.version)) do
      {:ok, []} -> :ok
      {:ok, found} -> {:error, {:has_dependents, found}}
      {:error, reason} -> {:error, {:dependents_unavailable, reason}}
    end
  end

  defp delete_entries(store, entries) do
    Enum.reduce_while(entries, :ok, fn entry, :ok ->
      case store.delete(entry.slug, entry.version) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp check_modifiable(%Entry{is_modifiable: true}), do: :ok
  defp check_modifiable(_entry), do: {:error, {:not_modifiable, :clone_required}}

  defp apply_update(update_fun, source) do
    case update_fun.(source) do
      %Source{} = updated -> {:ok, updated}
      other -> {:error, {:invalid_update, {:not_a_source, other}}}
    end
  end

  # An update may change content and the version string, but not the
  # system's identity (slug) or whether it's canonical: canonical-ness
  # comes from where content originated, and flipping it would also change
  # how a store files the entry. The result must still load, so a broken
  # edit is rejected instead of replacing a working system.
  defp check_update(old, new) do
    cond do
      module_key(new, "slug") != module_key(old, "slug") ->
        {:error, {:invalid_update, :slug_changed}}

      module_key(new, "library_requirement") != module_key(old, "library_requirement") ->
        {:error, {:invalid_update, :library_requirement_changed}}

      true ->
        check_loads(new)
    end
  end

  defp check_loads(source) do
    with {:ok, data} <- Loader.load_source(source),
         {:ok, _graph} <- Graph.build(data) do
      :ok
    else
      {:error, reason} -> {:error, {:invalid_update, reason}}
    end
  end

  defp module_key(%Source{module: %{"module" => module}}, key), do: module[key]
  defp module_key(_source, _key), do: nil

  # Overwrite the entry; if the version changed and the adapter files
  # versions separately, the old one is still listed and is removed.
  defp store_update(%Entry{} = entry, updated) do
    store = Store.adapter()
    new_entry = Entry.from_source(updated, entry.is_modifiable)

    with :ok <- store.put(new_entry, updated, true) do
      remove_stale_version(store, entry, new_entry)
    end
  end

  defp remove_stale_version(_store, %Entry{version: v}, %Entry{version: v}), do: :ok

  defp remove_stale_version(store, old, _new) do
    with {:ok, entries} <- store.list_entries() do
      if Enum.any?(entries, &(&1.slug == old.slug and &1.version == old.version)),
        do: store.delete(old.slug, old.version),
        else: :ok
    end
  end

  # A new system (created or cloned) must not collide with an installed
  # slug, nor with a bundled one that isn't installed yet: it would block
  # that bundled system forever (local content wins a slug), which is never
  # what creating or cloning is for.
  defp check_slug_free(slug) do
    with {:ok, slugs} <- RuleSystems.fetch_systems() do
      if slug in slugs, do: {:error, {:slug_taken, slug}}, else: :ok
    end
  end

  # Stores a new (created or cloned) system as modifiable, never
  # overwriting whatever the store already holds at its address.
  defp put_new(%Source{} = source, slug) do
    case Store.adapter().put(Entry.from_source(source, true), source, false) do
      :ok -> {:ok, slug}
      {:error, :already_exists} -> already_exists_error(slug)
      error -> error
    end
  end

  # check_slug_free/1 passed, yet the store has something at the slug's
  # address. Either a system was stored there since (a concurrent create),
  # or what's there isn't a system the store lists, e.g. a directory with
  # no module.toml. Listing again tells them apart. If listing fails, the
  # last successful listing (check_slug_free/1's, moments ago) had no such
  # system, so :slug_occupied is the better answer: :slug_taken would claim
  # a system exists that no listing has shown.
  defp already_exists_error(slug) do
    case Store.adapter().list_entries() do
      {:ok, entries} ->
        if Enum.any?(entries, &(&1.slug == slug)),
          do: {:error, {:slug_taken, slug}},
          else: {:error, {:slug_occupied, slug}}

      {:error, _} ->
        {:error, {:slug_occupied, slug}}
    end
  end

  # Cloning severs the link to the library's versioning: the clone isn't
  # canonical (no library_requirement), so it's never replaced by a sync.
  # Its version is kept as a record of what it was cloned from. overrides
  # holds the [module] values the caller gave (only "name"), already
  # trimmed with blanks dropped.
  defp as_clone(%Source{module: module_map} = source, new_slug, overrides) do
    module =
      module_map["module"]
      |> Map.merge(overrides)
      |> Map.put("slug", new_slug)
      |> Map.delete("library_requirement")

    %{source | module: Map.put(module_map, "module", module)}
  end
end
