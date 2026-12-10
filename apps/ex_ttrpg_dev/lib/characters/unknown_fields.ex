defmodule ExTTRPGDev.Characters.UnknownFields do
  @moduledoc """
  Keeps the keys of a saved character's JSON objects that this version of
  the library doesn't know, so they survive being loaded and saved back.

  A character saved by a newer library can carry fields an older one
  doesn't know. The older library ignores them, but it mustn't drop them:
  if it saves the character back, they'd be lost to the newer library too.
  So each JSON object that can gain fields is read into a struct (or map)
  whose `unknown_fields` holds every key it didn't recognise, and written
  back with them merged in. The library never reads `unknown_fields`, so
  they never change evaluation.

  Known fields always win: a key the object knows is never taken from
  `unknown_fields`, on read or write, even one it writes only sometimes
  (a decision's `"text"`).
  """

  @typedoc "A JSON object's unrecognised keys, with their decoded values."
  @type t :: %{optional(String.t()) => term()}

  @doc """
  The keys of the decoded JSON object `map` that aren't in `known_keys`.

  ## Examples

      iex> ExTTRPGDev.Characters.UnknownFields.take(%{"name" => "Misu", "future" => 1}, ["name"])
      %{"future" => 1}

  """
  @spec take(map(), [String.t()]) :: t()
  def take(map, known_keys) when is_map(map), do: Map.drop(map, known_keys)

  @doc """
  Merges `unknown` into the JSON object `encoded`, leaving out any key in
  `known_keys`, so a known field is never shadowed by an unknown one.

  ## Examples

      iex> ExTTRPGDev.Characters.UnknownFields.put(%{"name" => "Misu"}, %{"name" => "x", "text" => "y", "future" => 1}, ["name", "text"])
      %{"name" => "Misu", "future" => 1}

  """
  @spec put(map(), t(), [String.t()]) :: map()
  def put(encoded, unknown, known_keys) when is_map(unknown),
    do: unknown |> Map.drop(known_keys) |> Map.merge(encoded)
end
