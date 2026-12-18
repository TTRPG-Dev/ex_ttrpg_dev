defmodule ExTTRPGDevTest.Evaluated do
  @moduledoc false
  # Unwraps `Characters` reads that return `{:ok, value}` for a character
  # that can be evaluated, for tests that only check the value. A test of
  # the error itself calls the `Characters` function directly.

  alias ExTTRPGDev.Characters

  def resources!(system, character) do
    {:ok, resources} = Characters.resources(system, character)
    resources
  end
end
