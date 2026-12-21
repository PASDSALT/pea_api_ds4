%{
  configs: [
    %{
      name: "default",
      files: %{included: ["lib/", "test/"], excluded: []},
      strict: true,
      checks: %{
        enabled: [
          # Require public function specs. Dialyzer checks their types.
          {Credo.Check.Readability.Specs, []},
          # Check custom tagged tuples in with expressions.
          {Credo.Check.Readability.WithCustomTaggedTuple, []},
          # Require aliases for modules nested more than two levels.
          {Credo.Check.Design.AliasUsage, priority: :low, if_nested_deeper_than: 2},
          # Limit nesting and per-function complexity.
          {Credo.Check.Refactor.Nesting, max_nesting: 2},
          {Credo.Check.Refactor.CyclomaticComplexity, max_complexity: 9}
        ],
        disabled: [
          {Credo.Check.Readability.AliasOrder, []},
          {Credo.Check.Readability.StrictModuleLayout, []}
        ]
      }
    }
  ]
}
