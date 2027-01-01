defmodule AudioModeler.FilterDocTest do
  use ExUnit.Case, async: true

  doctest AudioModeler.Filter.Band
  doctest AudioModeler.Filter.Cut
  doctest AudioModeler.Filter.Spec
  doctest AudioModeler.Auralize
end
