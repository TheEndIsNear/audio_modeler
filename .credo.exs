%{
  configs: [
    %{
      name: "default",
      files: %{included: ["lib/", "test/", "priv/"], excluded: []},
      strict: true,
      checks: %{
        enabled: [
          {Credo.Check.Consistency.ExceptionNames},
          {Credo.Check.Consistency.LineEndings},
          {Credo.Check.Consistency.ParameterPatternMatching},
          {Credo.Check.Consistency.MultiAliasImportRequireUse},
          {Credo.Check.Consistency.UnusedVariableNames, false},
          {Credo.Check.Design.AliasUsage, false},
          {Credo.Check.Design.TagTODO, exit_status: 2},
          {Credo.Check.Design.TagFIXME, exit_status: 2},
          {Credo.Check.Readability.ModuleDoc},
          {Credo.Check.Readability.FunctionNames},
          {Credo.Check.Readability.LargeNumbers, false},
          {Credo.Check.Readability.MaxLineLength, false},
          {Credo.Check.Readability.ParenthesesOnZeroArityDefs},
          {Credo.Check.Readability.PredicateFunctionNames},
          {Credo.Check.Readability.RedundantBlankLines},
          {Credo.Check.Readability.Semicolon},
          {Credo.Check.Readability.SpaceAfterCommas},
          {Credo.Check.Readability.StringSigils, false},
          {Credo.Check.Readability.TrailingBlankLine},
          {Credo.Check.Readability.TrailingWhiteSpace},
          {Credo.Check.Readability.VariableNames},
          {Credo.Check.Refactor.CyclomaticComplexity, max_complexity: 12},
          {Credo.Check.Refactor.FunctionArity, max_arity: 8},
          {Credo.Check.Refactor.LongQuoteBlocks, false},
          {Credo.Check.Refactor.MapInto},
          {Credo.Check.Refactor.MatchInCondition},
          {Credo.Check.Refactor.NegatedConditionsInUnless},
          {Credo.Check.Refactor.NegatedConditionsWithElse},
          {Credo.Check.Refactor.Nesting, false},
          {Credo.Check.Refactor.UnlessWithElse},
          {Credo.Check.Refactor.WithClauses},
          {Credo.Check.Warning.BoolOperationOnStrings},
          {Credo.Check.Warning.ExpensiveEmptyEnumCheck},
          {Credo.Check.Warning.IExPry},
          {Credo.Check.Warning.IoInspect},
          {Credo.Check.Warning.LazyLogging},
          {Credo.Check.Warning.OperationOnSameValues},
          {Credo.Check.Warning.RaiseInsideRescue},
          {Credo.Check.Warning.UnusedEnumOperation},
          {Credo.Check.Warning.UnusedKeywordOperation},
          {Credo.Check.Warning.UnusedListOperation},
          {Credo.Check.Warning.UnusedStringOperation},
          {Credo.Check.Warning.UnusedTupleOperation}
        ]
      }
    }
  ]
}
