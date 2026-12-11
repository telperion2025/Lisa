# python_to_pascal units (vendored)

Two units from [telperion2025/python_to_pascal](https://github.com/telperion2025/python_to_pascal),
copied unchanged at commit `53bd14fc7aaca5d60c0e0cf5af8d812744d2e7be`
(`units/fpc/ArgParse/ArgParse.pas`, `units/fpc/PyTypes/PyTypes.pas`).
`pascal/lisarun.pas` uses ArgParse to read its command line.

## Licences

- **ArgParse.pas** is a translation of CPython's `Lib/argparse.py`
  (3.12 branch), so it is a derivative of PSF-licensed code and stays
  under the **Python Software Foundation License Version 2**
  (`LICENSE-PSF.txt`). CPython and its standard library are
  Copyright (c) Python Software Foundation. The project's MIT licence
  does not cover this file.
- **PyTypes.pas** is original python_to_pascal code under the **MIT**
  licence (`LICENSE-MIT.txt`).

## Summary of changes (PSF-2.0 term 3)

The python_to_pascal project's NOTICE.md entries for these units follow,
verbatim. No further changes were made when copying them here.

| Unit | Python module | CPython source file | Changes |
| units/fpc/ArgParse | argparse | Lib/argparse.py (3.12 branch, SHA 40533a4) | FPC-only new port (28th unit; no dialect down-ports). Faithful CPython-derived core + explicit FPC adaptation: `TArgumentParser`; `TArgument`; `TParsedArguments`; Pascal output accessors (`GetString/GetInteger/GetFloat/GetBoolean/GetList`, `Has`, `IsSet`, `ValueCount`); `ParseArgs`, `ParseKnownArgs`, `ParseArgsOrExit`, `ParseArgsNoArgs`; no Python dynamic `Namespace`. **Implemented:** optionals + positionals; `-x v`, `-xv`, `-x=v`, `--x v`, `--x=v`; short clusters; short/long aliases; unambiguous long `allow_abbrev`; `prefix_chars`; `dest`, `metavar`; `nargs` 1/?/*/+/N/REMAINDER (+ `OPTIONAL`, `ZERO_OR_MORE`, `ONE_OR_MORE`, `REMAINDER` constants); `type=string/integer/float` incl. Python numeric `inf`, `Infinity`, `nan`, underscores, signs/exponent where supported; `choices` (strings); `required`; scalar/list defaults; `SUPPRESS` output; `SetDefault`, `SetDefaults`, `SetDefaultSuppress`, `ClearDefault`, `GetDefault`, `SetArgumentDefault`, `SetArgumentDefaultSuppress`; `store`, `store_const`, `store_true`, `store_false`, `append`, `append_const`, `count`, `extend`, `help`, `version`, `BooleanOptionalAction`; `ConstValue`, `VersionText`, `HelpText`, `HelpSuppressed`; `prog`, `description`, `epilog`, `usage`, `add_help`, `format_usage`, `format_help`, `print_usage`, `print_help`; `AddArgumentGroup`, `AddMutuallyExclusiveGroup(required)`, `AddSubparsers`, `AddParser`, `AddParserAliases`, dest/required + subcommand aliases; `--`; `EArgParseError`, `EArgParseHelp`, `EArgParseVersion`, `EArgumentError`, `EArgumentTypeError`. Pascal `ParseArgs` raises `EArgParseError`; `ParseArgsOrExit` prints + `Halt(0/2)`; `-h` raises `EArgParseHelp`, version raises `EArgParseVersion`. **Documented gaps / simplifications:** no arbitrary callable `type`, `FileType`, `type=bool`; no integer/tuple `nargs`, per-nargs metavar lists; no custom `Action`, `HelpFormatter`, `formatter_class`, `conflict_handler`, `fromfile_prefix_chars`; no `nargs=SUPPRESS`, `SUPPRESS` help/const variants, `SUPPRESS` default alias string (explicit APIs); no `Namespace` merge/`namespace=`; no `parse_intermixed_args`, `parse_known_intermixed_args`, `allow_interspersed_args=False`, `allow_abbrev` full `=` nuance; no color/suggestions; no environment variables/shell completion; no print destination; no full nested matching before subparser; no subparsers `title`, `description`, `metavar`, `prog`, `parser_class`, `required` constructor shortcut beyond implemented, aliases are `AddParserAliases`; **`append` + non-scalar `nargs` output flattened** vs CPython list-of-lists; `append` `nargs` per-occurrence nested output not represented. `CPython`-style help matches tested byte-exact simple/nargs/subparsers + exclusive cases; other layouts approximate. **Verification real CPython 3.12:** simple/nargs/subparser help outputs diffed byte-exactly; parsing/actions/nargs/choices/defaults/required/aliases/abbrev/short clusters/subcommands/mutex checks; full CPython behavioral differential not claimed for documented gaps. Goldens generated from actual `/opt/local/bin/python3.12`. **105/105 tests pass warning-free, also `-Cr -Co`.** Stderr fix (2026-12-10): ParseArgsOrExit errors now go to stderr (exit 2); help/version remain stdout (exit 0). |
| units/fpc/PyTypes | (own infrastructure) | — | Shared canonical dynamic-array types (TByteArray/TDoubleArray/TIntArray/TInt64Array/TUInt64Array/TStringArray) so units alias one identical type instead of redeclaring look-alikes; TStringArray is SysUtils.TStringArray. Canonical generic TGenArray<T> declared here (2026-12-11) with the concrete arrays defined via specialize TGenArray<...>; TStringArray deliberately stays the SysUtils alias. Original code (MIT). 8/8 tests pass, also under -Cr -Co -Sew via the checked FPC suite (new CI job). |
