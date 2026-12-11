unit ArgParse;

{ ArgParse - Free Pascal port of Python's argparse module (FPC core).

  CPython Lib/argparse.py (3.12 branch, SHA 40533a4), translated as
  closely as Pascal permits. FPC adaptations are explicit; see NOTICE.

  FPC API:
    TArgumentParser.AddArgument -> TArgument properties (no Python kws)
    ParseArgs(TStringArray) / ParseKnownArgs -> TParsedArguments
    GetString/GetInteger/GetFloat/GetBoolean/GetList / Has / IsSet
    ParseArgsOrExit; FormatHelp/FormatUsage/PrintHelp/PrintUsage

  Implemented:
    - positional + optional; short/long aliases; `-x v`, `-xv`, `-x=v`,
      `--x v`, `--x=v`; short clusters; unambiguous long abbreviations;
      allow_abbrev; prefix_chars; `--`; intermixed optionals/positionals
    - nargs 1 ? * + N REMAINDER (OPTIONAL/ZERO_OR_MORE/ONE_OR_MORE)
    - type string/integer/float; choices(string); required; metavar; dest;
      defaults scalar/list + SUPPRESS + argument_default + SetDefaults;
      actions store, store_const, store_true, store_false, append,
      append_const, count, extend, help, version, BooleanOptionalAction
    - description/epilog/usage/prog/add_help; help + usage + error;
      argument groups; mutually exclusive groups + required
    - subparsers + aliases + required + dest; recursive child parsing;
      per-command help; `ParseKnownArgs`; `ParseArgsNoArgs`
    - exceptions replace CPython print + sys.exit for ParseArgs;
      ParseArgsOrExit reproduces output + Halt(0/2).

  Documented gaps:
    - no arbitrary callable type; no FileType; no type=bool; choices are
      strings; no custom Action; no custom HelpFormatter; output layout
      approximates CPython HelpFormatter, not byte-identical in all forms
    - no `nargs` integer tuple patterns; no per-nargs metavar lists;
      no `nargs=SUPPRESS`; no `formatter_class`; no `conflict_handler`;
      no `fromfile_prefix_chars`; no color; no typo suggestions
    - no custom Namespace or namespace= merge; no parse_intermixed_args;
      no `allow_interspersed_args=False`; no full CPython matching for
      all nargs combinations before subcommands; no subparsers title/
      description/metavar/prog/parser_class full details; no explicit
      `--flag=true` for BooleanOptionalAction; no `SUPPRESS` help alias
      other than `HelpSuppressed`; no `SUPPRESS` const
    - no environment variables; no shell completion; no printing to
      arbitrary streams; no `exit_on_error=False` fine-grained splitting
  See NOTICE.md. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, PyTypes;

type
  EArgParseError = class(EArgumentException);
  EArgParseHelp = class(EArgParseError);
  EArgParseVersion = class(EArgParseError);
  EArgumentTypeError = class(EArgParseError);
  EArgumentError = class(EArgParseError);

  TStringArray = PyTypes.TStringArray;

  TArgumentAction = (
    aaStore, aaStoreConst, aaStoreTrue, aaStoreFalse,
    aaAppend, aaAppendConst, aaCount, aaHelp, aaVersion,
    aaExtend, aaBooleanOptional
  );

  TArgumentType = (atString, atInteger, atDouble);

  TArgumentNargs = (
    anOne, anOptional, anZeroOrMore, anOneOrMore, anCount, anRemainder
  );

const
  ARG_OPTIONAL = '?';
  ARG_ZERO_OR_MORE = '*';
  ARG_ONE_OR_MORE = '+';
  ARG_REMAINDER = '...';
  ARG_SUPPRESS = '==SUPPRESS==';
  OPTIONAL = ARG_OPTIONAL;
  ZERO_OR_MORE = ARG_ZERO_OR_MORE;
  ONE_OR_MORE = ARG_ONE_OR_MORE;
  REMAINDER = ARG_REMAINDER;
  SUPPRESS = ARG_SUPPRESS;

type
  TArgument = class
  private
    FNames: TStringArray;
    FOptional: Boolean;
    FDest: string;
    FAction: TArgumentAction;
    FArgType: TArgumentType;
    FNargs: TArgumentNargs;
    FNargsCount: Integer;
    FRequired: Boolean;
    FChoices: TStringArray;
    FDefaultValue: string;
    FDefaultValues: TStringArray;
    FDefaultSet: Boolean;
    FDefaultSuppress: Boolean;
    FConstValue: string;
    FConstSet: Boolean;
    FHelp: string;
    FHelpSuppressed: Boolean;
    FMetavar: string;
    FVersion: string;
    FGroupID: Integer;
    FExclusiveGroupID: Integer;
    procedure SetNargs(Value: TArgumentNargs);
  public
    constructor Create(const Names: array of string; Optional: Boolean); reintroduce;
    property Names: TStringArray read FNames;
    property Optional: Boolean read FOptional;
    property Dest: string read FDest write FDest;
    property Action: TArgumentAction read FAction write FAction;
    property ArgType: TArgumentType read FArgType write FArgType;
    property Nargs: TArgumentNargs read FNargs write SetNargs;
    property NargsCount: Integer read FNargsCount write FNargsCount;
    property Required: Boolean read FRequired write FRequired;
    property Choices: TStringArray read FChoices write FChoices;
    property DefaultValue: string read FDefaultValue write FDefaultValue;
    property DefaultValues: TStringArray read FDefaultValues write FDefaultValues;
    property DefaultSet: Boolean read FDefaultSet write FDefaultSet;
    property DefaultSuppress: Boolean read FDefaultSuppress write FDefaultSuppress;
    property ConstValue: string read FConstValue write FConstValue;
    property ConstSet: Boolean read FConstSet write FConstSet;
    property HelpText: string read FHelp write FHelp;
    property HelpSuppressed: Boolean read FHelpSuppressed write FHelpSuppressed;
    property Metavar: string read FMetavar write FMetavar;
    property VersionText: string read FVersion write FVersion;
    property GroupID: Integer read FGroupID;
    property ExclusiveGroupID: Integer read FExclusiveGroupID;
  end;

  TArgValue = record
    Name: string;
    Values: TStringArray;
    Present: Boolean;
    IsSet: Boolean;
  end;

  TParsedArguments = class
  private
    FItems: array of TArgValue;
    FUnknown: TStringArray;
    function FindIndex(const Name: string): Integer;
  public
    procedure Clear;
    procedure Put(const Name: string; const Values: array of string;
      Present, IsSet: Boolean);
    procedure MergeFrom(const Other: TParsedArguments);
    function Has(const Name: string): Boolean;
    function IsSet(const Name: string): Boolean;
    function ValueCount(const Name: string): Integer;
    function GetRaw(const Name: string; const DefaultValue: string = ''): string;
    function GetString(const Name: string; const DefaultValue: string = ''): string;
    function GetInteger(const Name: string; const DefaultValue: Int64 = 0): Int64;
    function GetFloat(const Name: string; const DefaultValue: Double = 0.0): Double;
    function GetBoolean(const Name: string; const DefaultValue: Boolean = False): Boolean;
    function GetList(const Name: string): TStringArray;
    property Unknown: TStringArray read FUnknown write FUnknown;
  end;

  TArgumentParser = class;  { forward }

  TArgumentGroup = class
  private
    FParser: TArgumentParser;
    FGroupID: Integer;
  public
    function AddArgument(const Names: array of string): TArgument; overload;
    function AddArgument(const Name: string): TArgument; overload;
    property GroupID: Integer read FGroupID;
  end;

  TMutuallyExclusiveGroup = class(TArgumentGroup)
  private
    FRequired: Boolean;
    FExclusiveGroupID: Integer;
  public
    property Required: Boolean read FRequired write FRequired;
    property ExclusiveGroupID: Integer read FExclusiveGroupID;
  end;

  TSubparsers = class
  private
    FParser: TArgumentParser;
    FDest: string;
    FRequired: Boolean;
    FHelp: string;
    FMetavar: string;
    FNames: TStringArray;
    FAliases: array of TStringArray;
    FHelps: TStringArray;
    FParsers: array of TArgumentParser;
  public
    constructor Create(Parent: TArgumentParser; const Dest: string;
      Required: Boolean; const HelpText, Metavar: string); reintroduce;
    destructor Destroy; override;
    function AddParser(const Name: string; const HelpText: string = '';
      const Description: string = ''): TArgumentParser;
    function AddParserAliases(const Name: string; const Aliases: array of string;
      const HelpText: string = ''; const Description: string = ''): TArgumentParser;
    property Dest: string read FDest write FDest;
    property Required: Boolean read FRequired write FRequired;
    property HelpText: string read FHelp write FHelp;
    property Metavar: string read FMetavar write FMetavar;
  end;

  TArgumentParser = class
  private
    FProg, FDescription, FEpilog, FUsage, FPrefixChars: string;
    FArgumentDefault: string;
    FArgumentDefaultSet, FArgumentDefaultSuppress: Boolean;
    FAddHelp, FAllowAbbrev: Boolean;
    FArguments: array of TArgument;
    FGroups: array of TArgumentGroup;
    FGroupTitles, FGroupDescriptions: TStringArray;
    FExclusiveGroups: array of TMutuallyExclusiveGroup;
    FSubparsers: TSubparsers;
    FNextGroupID: Integer;

    function FindOption(const Name: string): TArgument;
    function FindPrefixedMatch(const Name: string): TArgument;
    function FindLongAbbreviation(const Name, InlineName: string): TArgument;
    function FormatArgName(A: TArgument): string;
    function FormatMetavar(A: TArgument): string;
    function FormatValuePattern(A: TArgument): string;
    function FormatOptionInvocation(A: TArgument): string;
    function FormatUsageFragment(A: TArgument): string;
    function FormatPositionalUsage(A: TArgument): string;
    function BuildUsage: string;
    function BuildHelp: string;
    function DisplayName(A: TArgument): string;
    procedure CheckConflict(const Names: array of string);
    procedure InitDefault(A: TArgument; var Output: TParsedArguments);
    function ConvertValue(A: TArgument; const Value: string): string;
    function ConvertValues(A: TArgument; const Values: array of string): TStringArray;
    procedure CheckMutualExclusion(A: TArgument; var Output: TParsedArguments);
    procedure CheckRequired(var Output: TParsedArguments);
    procedure ParseSimpleArgs(const ArgList: TStringArray;
      var Output: TParsedArguments; out Unknown: TStringArray);
    function ParseSubparsers(const ArgList: TStringArray;
      var Output: TParsedArguments; out Unknown: TStringArray): Boolean;
  public
    constructor Create(const Prog: string = ''; const Description: string = '';
      const Epilog: string = ''; const Usage: string = '';
      const PrefixChars: string = '-'; AddHelp: Boolean = True;
      AllowAbbrev: Boolean = True); reintroduce;
    destructor Destroy; override;

    function AddArgument(const Names: array of string): TArgument; overload;
    function AddArgument(const Name: string): TArgument; overload;
    function AddArgumentGroup(const Title: string; const Description: string = ''): TArgumentGroup;
    function AddMutuallyExclusiveGroup(Required: Boolean = False): TMutuallyExclusiveGroup;
    function AddSubparsers(const Dest: string = ''; Required: Boolean = False;
      const HelpText: string = ''; const Metavar: string = ''): TSubparsers;

    procedure SetDefault(const Name, Value: string);
    procedure SetDefaults(const Defaults: array of string);  { name,value pairs }
    procedure SetDefaultSuppress(const Name: string);
    procedure ClearDefault(const Name: string);
    function GetDefault(const Name: string): string;
    procedure SetArgumentDefault(const Value: string);
    procedure SetArgumentDefaultSuppress;

    function ParseArgs(const ArgList: TStringArray): TParsedArguments;
    function ParseKnownArgs(const ArgList: TStringArray): TParsedArguments;
    function ParseArgsNoArgs: TParsedArguments;
    function ParseArgsOrExit(const ArgList: TStringArray): TParsedArguments;
    function FormatUsage: string;
    function FormatHelp: string;
    procedure PrintUsage;
    procedure PrintHelp;

    property Prog: string read FProg write FProg;
    property Description: string read FDescription write FDescription;
    property Epilog: string read FEpilog write FEpilog;
    property Usage: string read FUsage write FUsage;
    property PrefixChars: string read FPrefixChars write FPrefixChars;
    property AllowAbbrev: Boolean read FAllowAbbrev write FAllowAbbrev;
    property AddHelp: Boolean read FAddHelp;
  end;

function ArgParse(const Prog: string = ''; const Description: string = ''): TArgumentParser;
function Strings(const Items: array of string): TStringArray;

implementation

function Strings(const Items: array of string): TStringArray;
var I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Items));
  for I := 0 to High(Items) do Result[I] := Items[I];
end;

function ArgParse(const Prog, Description: string): TArgumentParser;
begin
  Result := TArgumentParser.Create(Prog, Description);
end;

function CopyStrings(const A: array of string): TStringArray;
var I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

function ConcatStrings(const A, B: array of string): TStringArray;
var I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A) + Length(B));
  for I := 0 to High(A) do Result[I] := A[I];
  for I := 0 to High(B) do Result[Length(A) + I] := B[I];
end;

function AppendString(const A: array of string; const S: string): TStringArray;
begin
  Result := CopyStrings(A);
  SetLength(Result, Length(Result) + 1);
  Result[High(Result)] := S;
end;

function ContainsStr(const A: array of string; const S: string): Boolean;
var I: Integer;
begin
  Result := False;
  for I := 0 to High(A) do
    if A[I] = S then begin
      Result := True;
      Exit;
    end;
end;

function JoinStr(const A: array of string; const Sep: string): string;
var I: Integer;
begin
  Result := '';
  for I := 0 to High(A) do
  begin
    if I > 0 then Result := Result + Sep;
    Result := Result + A[I];
  end;
end;

function Underscore(const S: string): string;
var I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if Result[I] = '-' then Result[I] := '_';
end;

function StripPrefix(const S, PrefixChars: string): string;
begin
  Result := S;
  if Result = '' then Exit;
  if Pos(Result[1], PrefixChars) > 0 then Delete(Result, 1, 1);
  if (Length(Result) > 0) and (Pos(Result[1], PrefixChars) > 0) then
    Delete(Result, 1, 1);
end;

function Quote(const S: string): string;
var I: Integer;
begin
  Result := '''';
  for I := 1 to Length(S) do
  begin
    if S[I] = '''' then Result := Result + ''''''
    else if S[I] = '\' then Result := Result + '\\'
    else if S[I] = #10 then Result := Result + '\n'
    else if S[I] = #13 then Result := Result + '\r'
    else if S[I] = #9 then Result := Result + '\t'
    else Result := Result + S[I];
  end;
  Result := Result + '''';
end;

function IsDigit(C: Char): Boolean;
begin
  Result := (C >= '0') and (C <= '9');
end;

function CleanNumericUnderscores(const S: string): string;
var I, N: Integer;
begin
  { Python numeric underscores: accept digit_digit underscores;
    invalid placements remain rejected. }
  Result := ''; N := Length(S);
  for I := 1 to N do
  begin
    if S[I] = '_' then
    begin
      if (I > 1) and (I < N) and IsDigit(S[I - 1]) and IsDigit(S[I + 1]) then
        Continue
      else
      begin
        Result := Result + S[I];
        Continue;
      end;
    end;
    Result := Result + S[I];
  end;
end;

function ParseDoubleValue(const S: string; out Value: Double): Boolean;
var T, L, NumPart: string; Code: Integer;
begin
  Result := False; Value := 0; T := Trim(S); if T = '' then Exit; L := AnsiLowerCase(T);
  NumPart := L;
  if (NumPart[1] = '+') or (NumPart[1] = '-') then NumPart := Copy(NumPart, 2, Length(NumPart));
  if NumPart = 'nan' then begin
    Value := NaN;
    Result := True;
    Exit;
  end;
  if (L = 'nan') or (L = '+nan') or (L = '-nan') then begin
    Value := NaN;
    Result := True;
    Exit;
  end;
  if (NumPart = 'inf') or (NumPart = 'infinity') then
  begin
    if L[1] = '-' then Value := NegInfinity else Value := Infinity;
    Result := True; Exit;
  end;
  if (L = 'inf') or (L = 'infinity') or (L = '+inf') or (L = '+infinity') then
  begin
    Value := Infinity;
    Result := True;
    Exit;
  end;
  if (L = '-inf') or (L = '-infinity') then begin
    Value := NegInfinity;
    Result := True;
    Exit;
  end;
  Val(CleanNumericUnderscores(T), Value, Code); Result := Code = 0;
end;

function IsOptionLike(const S: string; const PrefixChars: string): Boolean;
begin
  Result := False;
  if S = '' then Exit;
  if Pos(S[1], PrefixChars) = 0 then Exit;
  if S = '-' then Exit;
  { numeric negatives are positional unless numeric options exist }
  if (Length(S) > 1) and IsDigit(S[2]) then Exit;
  Result := True;
end;

function SplitInlineValue(const Tok: string; out Name, Value: string;
  out HasValue: Boolean): Boolean;
var Eq: Integer;
begin
  Eq := Pos('=', Tok);
  Result := Eq > 0;
  HasValue := Result;
  if Result then
  begin
    Name := Copy(Tok, 1, Eq - 1);
    Value := Copy(Tok, Eq + 1, Length(Tok));
  end
  else
  begin
    Name := Tok;
    Value := '';
  end;
end;

function BoolNoName(const LongName, PrefixChars: string): string;
begin
  if (Length(LongName) > 2) and (LongName[1] = PrefixChars[1]) and
     (LongName[2] = PrefixChars[1]) then
    Result := LongName[1] + LongName[1] + 'no-' + Copy(LongName, 3, Length(LongName))
  else if LongName <> '' then
    Result := LongName[1] + 'no-' + Copy(LongName, 2, Length(LongName))
  else
    Result := '';
end;

function FirstOptionName(A: TArgument; const PrefixChars: string): string;
var I: Integer;
begin
  Result := '';
  for I := 0 to High(A.Names) do
    if (Length(A.Names[I]) = 2) and (Pos(A.Names[I][1], PrefixChars) > 0) then
    begin
      Result := A.Names[I];
      Exit;
    end;
  for I := 0 to High(A.Names) do
    if Pos(A.Names[I][1], PrefixChars) > 0 then
    begin
      Result := A.Names[I];
      Exit;
    end;
  if Length(A.Names) > 0 then Result := A.Names[0];
end;

function FirstLongOptionName(A: TArgument; const PrefixChars: string): string;
var I: Integer;
begin
  Result := '';
  for I := 0 to High(A.Names) do
    if (Length(A.Names[I]) > 2) and (A.Names[I][1] = PrefixChars[1]) and
       (A.Names[I][2] = PrefixChars[1]) then
    begin
      Result := A.Names[I];
      Exit;
    end;
end;

procedure TArgument.SetNargs(Value: TArgumentNargs);
begin
  FNargs := Value;
  if not FOptional then
    FRequired := Value in [anOne, anOneOrMore, anCount];
end;

{ ---- TArgument ---- }

constructor TArgument.Create(const Names: array of string; Optional: Boolean);
begin
  inherited Create;
  FNames := CopyStrings(Names);
  FOptional := Optional;
  FDest := '';
  FAction := aaStore;
  FArgType := atString;
  FNargs := anOne;
  FNargsCount := 1;
  FRequired := False;
  FChoices := nil;
  FDefaultValue := '';
  FDefaultValues := nil;
  FDefaultSet := False;
  FDefaultSuppress := False;
  FConstValue := '';
  FConstSet := False;
  FHelp := '';
  FHelpSuppressed := False;
  FMetavar := '';
  FVersion := '';
  FGroupID := -1;
  FExclusiveGroupID := -1;
end;

{ ---- TParsedArguments ---- }

procedure TParsedArguments.Clear;
begin
  FItems := nil;
  FUnknown := nil;
end;

function TParsedArguments.FindIndex(const Name: string): Integer;
var I: Integer;
begin
  Result := -1;
  for I := 0 to High(FItems) do
    if FItems[I].Name = Name then begin
      Result := I;
      Exit;
    end;
end;

procedure TParsedArguments.Put(const Name: string; const Values: array of string;
  Present, IsSet: Boolean);
var I, J: Integer;
begin
  I := FindIndex(Name);
  if I < 0 then
  begin
    SetLength(FItems, Length(FItems) + 1);
    I := High(FItems);
    FItems[I].Name := Name;
  end;
  FItems[I].Values := nil;
  SetLength(FItems[I].Values, Length(Values));
  for J := 0 to High(Values) do FItems[I].Values[J] := Values[J];
  FItems[I].Present := Present;
  FItems[I].IsSet := IsSet;
end;

procedure TParsedArguments.MergeFrom(const Other: TParsedArguments);
var I: Integer;
begin
  if Other = nil then Exit;
  for I := 0 to High(Other.FItems) do
    Put(Other.FItems[I].Name, Other.FItems[I].Values,
      Other.FItems[I].Present, Other.FItems[I].IsSet);
end;

function TParsedArguments.Has(const Name: string): Boolean;
var I: Integer;
begin
  I := FindIndex(Name);
  Result := (I >= 0) and FItems[I].Present;
end;

function TParsedArguments.IsSet(const Name: string): Boolean;
var I: Integer;
begin
  I := FindIndex(Name);
  Result := (I >= 0) and FItems[I].IsSet;
end;

function TParsedArguments.ValueCount(const Name: string): Integer;
var I: Integer;
begin
  I := FindIndex(Name);
  if I < 0 then Result := 0 else Result := Length(FItems[I].Values);
end;

function TParsedArguments.GetRaw(const Name, DefaultValue: string): string;
var I: Integer;
begin
  I := FindIndex(Name);
  if (I < 0) or not FItems[I].Present or (Length(FItems[I].Values) = 0) then
    Result := DefaultValue
  else
    Result := FItems[I].Values[0];
end;

function TParsedArguments.GetString(const Name, DefaultValue: string): string;
begin
  Result := GetRaw(Name, DefaultValue);
end;

function TParsedArguments.GetInteger(const Name: string; const DefaultValue: Int64): Int64;
var Raw: string;
begin
  Raw := GetRaw(Name, '');
  if Raw = '' then Result := DefaultValue else Result := StrToInt64(Raw);
end;

function TParsedArguments.GetFloat(const Name: string; const DefaultValue: Double): Double;
var Raw: string; Value: Double;
begin
  Raw := GetRaw(Name, ''); if Raw = '' then Result := DefaultValue
  else if ParseDoubleValue(Raw, Value) then Result := Value
  else raise EArgumentTypeError.Create('invalid float value: ' + Quote(Raw));
end;

function TParsedArguments.GetBoolean(const Name: string; const DefaultValue: Boolean): Boolean;
var Raw: string;
begin
  Raw := AnsiLowerCase(GetRaw(Name, ''));
  if Raw = '' then Result := DefaultValue
  else if ContainsStr(['1','true','yes','on','y','t'], Raw) then Result := True
  else if ContainsStr(['0','false','no','off','n','f'], Raw) then Result := False
  else raise EArgumentTypeError.Create('invalid bool value: ' + Quote(Raw));
end;

function TParsedArguments.GetList(const Name: string): TStringArray;
var I, J: Integer;
begin
  Result := nil;
  I := FindIndex(Name);
  if I < 0 then Exit;
  SetLength(Result, Length(FItems[I].Values));
  for J := 0 to High(FItems[I].Values) do Result[J] := FItems[I].Values[J];
end;

{ ---- TArgumentGroup ---- }

function TArgumentGroup.AddArgument(const Names: array of string): TArgument;
begin
  Result := FParser.AddArgument(Names);
  Result.FGroupID := FGroupID;
  if Self is TMutuallyExclusiveGroup then
    Result.FExclusiveGroupID := TMutuallyExclusiveGroup(Self).FExclusiveGroupID;
end;

function TArgumentGroup.AddArgument(const Name: string): TArgument;
begin
  Result := AddArgument(Strings([Name]));
end;

{ ---- TSubparsers ---- }

constructor TSubparsers.Create(Parent: TArgumentParser; const Dest: string;
  Required: Boolean; const HelpText, Metavar: string);
begin
  inherited Create;
  FParser := Parent; FDest := Dest; FRequired := Required;
  FHelp := HelpText; FMetavar := Metavar;
end;

destructor TSubparsers.Destroy;
var I: Integer;
begin
  for I := 0 to High(FParsers) do FParsers[I].Free;
  inherited Destroy;
end;

function TSubparsers.AddParser(const Name, HelpText, Description: string): TArgumentParser;
begin
  Result := AddParserAliases(Name, [], HelpText, Description);
end;

function TSubparsers.AddParserAliases(const Name: string;
  const Aliases: array of string; const HelpText, Description: string): TArgumentParser;
begin
  Result := TArgumentParser.Create(FParser.FProg + ' ' + Name, Description,
    '', '', FParser.FPrefixChars, True, FParser.FAllowAbbrev);
  SetLength(FNames, Length(FNames) + 1); FNames[High(FNames)] := Name;
  SetLength(FAliases, Length(FAliases) + 1); FAliases[High(FAliases)] := CopyStrings(Aliases);
  SetLength(FHelps, Length(FHelps) + 1); FHelps[High(FHelps)] := HelpText;
  SetLength(FParsers, Length(FParsers) + 1); FParsers[High(FParsers)] := Result;
end;

{ ---- parser construction ---- }

constructor TArgumentParser.Create(const Prog, Description, Epilog, Usage,
  PrefixChars: string; AddHelp, AllowAbbrev: Boolean);
var A: TArgument;
begin
  inherited Create;
  FProg := Prog;
  if FProg = '' then FProg := ExtractFileName(ParamStr(0));
  FDescription := Description; FEpilog := Epilog; FUsage := Usage;
  FPrefixChars := PrefixChars; if FPrefixChars = '' then FPrefixChars := '-';
  FAddHelp := AddHelp; FAllowAbbrev := AllowAbbrev;
  FArguments := nil; FGroups := nil; FGroupTitles := nil;
  FGroupDescriptions := nil; FExclusiveGroups := nil; FSubparsers := nil;
  FNextGroupID := 0;
  if FAddHelp then
  begin
    A := AddArgument(Strings([FPrefixChars[1] + 'h',
      FPrefixChars[1] + FPrefixChars[1] + 'help']));
    A.Action := aaHelp;
    A.HelpText := 'show this help message and exit';
  end;
end;

destructor TArgumentParser.Destroy;
var I: Integer;
begin
  for I := 0 to High(FArguments) do FArguments[I].Free;
  for I := 0 to High(FGroups) do FGroups[I].Free;
  FSubparsers.Free;   { FPC permits Nil.Free }
  inherited Destroy;
end;

procedure TArgumentParser.CheckConflict(const Names: array of string);
var I, J: Integer;
begin
  for I := 0 to High(Names) do
  begin
    if Names[I] = '' then raise EArgParseError.Create('empty option string');
    for J := 0 to High(FArguments) do
      if ContainsStr(FArguments[J].Names, Names[I]) then
        raise EArgParseError.Create('conflicting option string: ' + Names[I]);
    for J := I + 1 to High(Names) do
      if Names[I] = Names[J] then
        raise EArgParseError.Create('conflicting option string: ' + Names[I]);
  end;
end;

function TArgumentParser.AddArgument(const Names: array of string): TArgument;
var
  I: Integer; Optional: Boolean; FirstName, DestName, LongName: string;
  FoundLong: Boolean;
begin
  if Length(Names) = 0 then raise EArgParseError.Create('add_argument requires a name');
  FirstName := Names[0];
  if FirstName = '' then raise EArgParseError.Create('empty option string');
  Optional := Pos(FirstName[1], FPrefixChars) > 0;
  CheckConflict(Names);

  Result := TArgument.Create(Names, Optional);
  Result.FGroupID := FNextGroupID; Inc(FNextGroupID);
  SetLength(FArguments, Length(FArguments) + 1);
  FArguments[High(FArguments)] := Result;

  if not Optional then
  begin
    if Length(Names) <> 1 then
      raise EArgParseError.Create('positional argument takes one name');
    Result.Dest := Underscore(Names[0]); Result.Required := True;
  end
  else
  begin
    FoundLong := False; DestName := '';
    for I := 0 to High(Names) do
    begin
      if (Length(Names[I]) > 2) and (Names[I][1] = FPrefixChars[1]) and
         (Names[I][2] = FPrefixChars[1]) and not FoundLong then
      begin
        LongName := Copy(Names[I], 3, Length(Names[I]) - 2);
        DestName := LongName; FoundLong := True;
      end;
    end;
    if DestName = '' then
    begin
      DestName := StripPrefix(Names[0], FPrefixChars);
      if DestName = '' then raise EArgParseError.Create('invalid option name');
    end;
    Result.Dest := Underscore(DestName);
  end;

  if FArgumentDefaultSuppress then Result.FDefaultSuppress := True
  else if FArgumentDefaultSet then
  begin
    Result.FDefaultValue := FArgumentDefault;
    Result.FDefaultSet := True;
  end;
end;

function TArgumentParser.AddArgument(const Name: string): TArgument;
begin
  Result := AddArgument(Strings([Name]));
end;

function TArgumentParser.AddArgumentGroup(const Title, Description: string): TArgumentGroup;
var G: TArgumentGroup;
begin
  G := TArgumentGroup.Create; G.FParser := Self; G.FGroupID := FNextGroupID;
  Inc(FNextGroupID);
  SetLength(FGroups, Length(FGroups) + 1); FGroups[High(FGroups)] := G;
  SetLength(FGroupTitles, Length(FGroupTitles) + 1); FGroupTitles[High(FGroupTitles)] := Title;
  SetLength(FGroupDescriptions, Length(FGroupDescriptions) + 1);
  FGroupDescriptions[High(FGroupDescriptions)] := Description;
  Result := G;
end;

function TArgumentParser.AddMutuallyExclusiveGroup(Required: Boolean): TMutuallyExclusiveGroup;
var Base: TArgumentGroup;
begin
  Base := AddArgumentGroup('', ''); Base.Free;   { slot temporarily added }
  { replace appended plain group with exclusive group in same slot }
  Result := TMutuallyExclusiveGroup.Create; Result.FParser := Self;
  Result.FGroupID := FNextGroupID - 1;
  Result.FExclusiveGroupID := Length(FExclusiveGroups); Result.FRequired := Required;
  FGroups[High(FGroups)] := Result;
  SetLength(FExclusiveGroups, Length(FExclusiveGroups) + 1);
  FExclusiveGroups[High(FExclusiveGroups)] := Result;
end;

function TArgumentParser.AddSubparsers(const Dest: string; Required: Boolean;
  const HelpText, Metavar: string): TSubparsers;
begin
  if FSubparsers <> nil then raise EArgParseError.Create('multiple subparsers');
  FSubparsers := TSubparsers.Create(Self, Dest, Required, HelpText, Metavar);
  Result := FSubparsers;
end;

procedure TArgumentParser.SetDefault(const Name, Value: string);
var I: Integer; Norm: string; Hidden: TArgument;
begin
  Norm := Underscore(Name);
  for I := 0 to High(FArguments) do
    if FArguments[I].Dest = Norm then
    begin
      FArguments[I].FDefaultValue := Value;
      FArguments[I].FDefaultSet := True; FArguments[I].FDefaultSuppress := False;
      Exit;
    end;
  Hidden := TArgument.Create([], False); Hidden.Dest := Norm;
  Hidden.FDefaultValue := Value; Hidden.FDefaultSet := True;
  SetLength(FArguments, Length(FArguments) + 1); FArguments[High(FArguments)] := Hidden;
end;

procedure TArgumentParser.SetDefaults(const Defaults: array of string);
var I: Integer;
begin
  I := 0;
  while I + 1 <= High(Defaults) do
  begin
    SetDefault(Defaults[I], Defaults[I + 1]);
    Inc(I, 2);
  end;
end;

procedure TArgumentParser.SetDefaultSuppress(const Name: string);
var I: Integer; Norm: string;
begin
  Norm := Underscore(Name);
  for I := 0 to High(FArguments) do
    if FArguments[I].Dest = Norm then
    begin
      FArguments[I].FDefaultSuppress := True;
      FArguments[I].FDefaultSet := False;
      Exit;
    end;
  SetDefault(Name, ''); FArguments[High(FArguments)].FDefaultSuppress := True;
end;

procedure TArgumentParser.ClearDefault(const Name: string);
var I: Integer;
begin
  for I := 0 to High(FArguments) do
    if FArguments[I].Dest = Underscore(Name) then
    begin
      FArguments[I].FDefaultSet := False; FArguments[I].FDefaultValue := '';
      FArguments[I].FDefaultValues := nil; FArguments[I].FDefaultSuppress := False; Exit;
    end;
end;

function TArgumentParser.GetDefault(const Name: string): string;
var I: Integer;
begin
  Result := '';
  for I := 0 to High(FArguments) do
    if FArguments[I].Dest = Underscore(Name) then
      if FArguments[I].FDefaultSet then Result := FArguments[I].FDefaultValue;
end;

procedure TArgumentParser.SetArgumentDefault(const Value: string);
begin
  FArgumentDefault := Value;
  FArgumentDefaultSet := True;
  FArgumentDefaultSuppress := False;
end;

procedure TArgumentParser.SetArgumentDefaultSuppress;
begin
  FArgumentDefaultSuppress := True;
  FArgumentDefaultSet := False;
end;

{ ---- matching + formatting ---- }

function TArgumentParser.FindOption(const Name: string): TArgument;
var I, J: Integer;
begin
  Result := nil;
  for I := 0 to High(FArguments) do
    for J := 0 to High(FArguments[I].Names) do
      if FArguments[I].Names[J] = Name then
      begin
        Result := FArguments[I];
        Exit;
      end;
end;

function TArgumentParser.FindPrefixedMatch(const Name: string): TArgument;
var I, J: Integer; Matches: TStringArray; Args: array of TArgument;
begin
  Result := nil; Matches := nil; Args := nil;
  if not FAllowAbbrev then Exit;
  if (Length(Name) < 3) or (Name[1] <> FPrefixChars[1]) or
     (Name[2] <> FPrefixChars[1]) then Exit;
  for I := 0 to High(FArguments) do
    for J := 0 to High(FArguments[I].Names) do
      if (Length(FArguments[I].Names[J]) >= Length(Name)) and
         (Copy(FArguments[I].Names[J], 1, Length(Name)) = Name) then
      begin
        if not ContainsStr(Matches, FArguments[I].Names[J]) then
        begin
          Matches := AppendString(Matches, FArguments[I].Names[J]);
          SetLength(Args, Length(Args) + 1); Args[High(Args)] := FArguments[I];
        end;
      end;
  if Length(Matches) = 1 then Result := Args[0]
  else if Length(Matches) > 1 then
    raise EArgParseError.CreateFmt('ambiguous option: %s could match %s',
      [Name, JoinStr(Matches, ', ')]);
end;

function TArgumentParser.FindLongAbbreviation(const Name, InlineName: string): TArgument;
begin
  Result := FindPrefixedMatch(Name);
  if (Result = nil) and (InlineName <> Name) then Result := FindPrefixedMatch(InlineName);
end;

function TArgumentParser.FormatArgName(A: TArgument): string;
begin
  if A.Metavar <> '' then Result := A.Metavar
  else if A.Optional then Result := AnsiUpperCase(Underscore(A.Dest))
  else Result := Underscore(A.Dest);
  if Result = '' then Result := A.Dest;
end;

function TArgumentParser.FormatMetavar(A: TArgument): string;
begin
  case A.Action of
    aaStoreTrue, aaStoreFalse, aaStoreConst, aaAppendConst, aaCount,
    aaHelp, aaVersion, aaBooleanOptional: Result := '';
  else
    Result := FormatArgName(A);
  end;
end;

function TArgumentParser.FormatValuePattern(A: TArgument): string;
var M, Parts: string; I: Integer;
begin
  M := FormatMetavar(A); Result := '';
  if M = '' then Exit;
  if (Length(A.Choices) > 0) then
  begin
    Parts := '{' + JoinStr(A.Choices, ',') + '}';
    { replace M in generated patterns with choice set }
    case A.Nargs of
      anOne: begin
        Result := Parts;
        Exit;
      end;
      anOptional: begin
        Result := '[' + Parts + ']';
        Exit;
      end;
      anZeroOrMore: begin
        Result := '[' + Parts + ' ...]';
        Exit;
      end;
      anOneOrMore: begin
        Result := Parts + ' [' + Parts + ' ...]';
        Exit;
      end;
    end;
  end;
  case A.Nargs of
    anOne: Result := M;
    anOptional: Result := '[' + M + ']';
    anZeroOrMore: Result := '[' + M + ' ...]';
    anOneOrMore: Result := M + ' [' + M + ' ...]';
    anCount:
      begin
        Parts := '';
        for I := 1 to A.NargsCount do
        begin
          if I > 1 then Parts := Parts + ' ';
          Parts := Parts + M;
        end;
        Result := Parts;
      end;
    anRemainder: Result := '...';
  end;
end;

function TArgumentParser.FormatOptionInvocation(A: TArgument): string;
var I: Integer; Suffix, NoName, LongName: string; Names: TStringArray;
begin
  Suffix := FormatValuePattern(A); Names := nil;
  for I := 0 to High(A.Names) do
    if Suffix <> '' then Names := AppendString(Names, A.Names[I] + ' ' + Suffix)
    else Names := AppendString(Names, A.Names[I]);
  if A.Action = aaBooleanOptional then
  begin
    LongName := FirstLongOptionName(A, FPrefixChars);
    NoName := BoolNoName(LongName, FPrefixChars);
    if NoName <> '' then Names := AppendString(Names, NoName);
  end;
  Result := JoinStr(Names, ', ');
end;

function TArgumentParser.FormatUsageFragment(A: TArgument): string;
var Name, Suffix, NoName, LongName: string;
begin
  if not A.Optional then begin
    Result := FormatPositionalUsage(A);
    Exit;
  end;
  Name := FirstOptionName(A, FPrefixChars); Suffix := FormatValuePattern(A);
  if Suffix <> '' then Result := Name + ' ' + Suffix else Result := Name;
  if A.Action = aaBooleanOptional then
  begin
    LongName := FirstLongOptionName(A, FPrefixChars); NoName := BoolNoName(LongName, FPrefixChars);
    if NoName <> '' then Result := '(' + Result + ' | ' + NoName + ')';
  end;
  if not A.Required then
  begin
    if Result[1] = '(' then
      Result := '[' + Copy(Result, 2, Length(Result) - 1) + ']'
    else Result := '[' + Result + ']';
  end;
end;

function TArgumentParser.FormatPositionalUsage(A: TArgument): string;
var M: string; C: TStringArray;
begin
  M := FormatMetavar(A);
  if Length(A.Choices) > 0 then
  begin
    C := A.Choices; M := '{' + JoinStr(C, ',') + '}';
  end;
  case A.Nargs of
    anOne: Result := M;
    anOptional: Result := '[' + M + ']';
    anZeroOrMore: Result := '[' + M + ' ...]';
    anOneOrMore: Result := M + ' [' + M + ' ...]';
    anCount: Result := FormatValuePattern(A);   { choices not specially rendered for N }
    anRemainder: Result := '...';
  else Result := M;
  end;
end;

function TArgumentParser.DisplayName(A: TArgument): string;
begin
  if Length(A.Names) = 0 then Result := A.Dest else Result := JoinStr(A.Names, '/');
end;

function TArgumentParser.BuildUsage: string;
var
  I, J, K, G, GID: Integer; Parts, GroupParts, ChoiceNames: TStringArray;
  Frag, Part, Choice, SubUsage: string; A: TArgument;
begin
  Parts := nil;
  for I := 0 to High(FArguments) do
  begin
    A := FArguments[I];
    if (not A.Optional) or (Length(A.Names) = 0) or A.FHelpSuppressed then Continue;
    if A.FExclusiveGroupID >= 0 then Continue;
    Parts := AppendString(Parts, FormatUsageFragment(A));
  end;

  for G := 0 to High(FExclusiveGroups) do
  begin
    GID := FExclusiveGroups[G].FExclusiveGroupID; GroupParts := nil;
    for I := 0 to High(FArguments) do
      if FArguments[I].FExclusiveGroupID = GID then
      begin
        Frag := FormatUsageFragment(FArguments[I]);
        { strip own [] then group wrapper re-applies }
        if not FArguments[I].Required and (Length(Frag) >= 2) and
           (Frag[1] = '[') and (Frag[Length(Frag)] = ']') then
          Frag := Copy(Frag, 2, Length(Frag) - 2);
        GroupParts := AppendString(GroupParts, Frag);
      end;
    if Length(GroupParts) > 0 then
    begin
      Part := '(' + JoinStr(GroupParts, ' | ') + ')';
      if FExclusiveGroups[G].Required then Parts := AppendString(Parts, Part)
      else Parts := AppendString(Parts, '[' + Part + ']');
    end;
  end;

  for I := 0 to High(FArguments) do
  begin
    A := FArguments[I];
    if A.Optional or (Length(A.Names) = 0) then Continue;
    Parts := AppendString(Parts, FormatPositionalUsage(A));
  end;

  if FSubparsers <> nil then
  begin
    ChoiceNames := nil;
    for J := 0 to High(FSubparsers.FNames) do
    begin
      ChoiceNames := AppendString(ChoiceNames, FSubparsers.FNames[J]);
      for K := 0 to High(FSubparsers.FAliases[J]) do
        ChoiceNames := AppendString(ChoiceNames, FSubparsers.FAliases[J][K]);
    end;
    if FSubparsers.FMetavar <> '' then Choice := FSubparsers.FMetavar
    else if Length(ChoiceNames) > 0 then Choice := '{' + JoinStr(ChoiceNames, ',') + '}'
    else Choice := '{command}';
    SubUsage := Choice + ' ...';
    if FSubparsers.FRequired then Parts := AppendString(Parts, SubUsage)
    else Parts := AppendString(Parts, '[' + SubUsage + ']');
  end;

  Result := FProg; if Length(Parts) > 0 then Result := Result + ' ' + JoinStr(Parts, ' ');
end;

function TArgumentParser.BuildHelp: string;
var
  I, J, K, ColWidth, Len, GID, GI: Integer; S: string; A: TArgument;
  PosNames, PosHelps, OptNames, OptHelps, SubNames, SubHelps: TStringArray;
  GroupNames, GroupHelps: TStringArray; SubAggregate: string;
  CustomGroupIDs: array of Integer;

  function IsCustomGroup(AGID: Integer): Boolean;
  var X: Integer;
  begin
    Result := False;
    for X := 0 to High(CustomGroupIDs) do
      if CustomGroupIDs[X] = AGID then begin
        Result := True;
        Exit;
      end;
  end;

  procedure RenderOptionSection(const Title, Description: string;
    const Names, Helps: array of string);
  var X: Integer; Line: string;
  begin
    if Length(Names) = 0 then Exit;
    Result := Result + Title + ':' + #10;
    if Description <> '' then Result := Result + Description + #10 + #10;
    for X := 0 to High(Names) do
    begin
      Line := '  ' + Names[X]; if Helps[X] <> '' then
      begin
        while Length(Line) < ColWidth + 2 do Line := Line + ' ';
        Line := Line + Helps[X];
      end;
      Result := Result + Line + #10;
    end; Result := Result + #10;
  end;

begin
  PosNames := nil; PosHelps := nil; OptNames := nil; OptHelps := nil;
  SubNames := nil; SubHelps := nil; CustomGroupIDs := nil;

  for GI := 0 to High(FGroups) do
    if not (FGroups[GI] is TMutuallyExclusiveGroup) and
       (GI <= High(FGroupTitles)) and (FGroupTitles[GI] <> '') then
    begin
      SetLength(CustomGroupIDs, Length(CustomGroupIDs) + 1);
      CustomGroupIDs[High(CustomGroupIDs)] := FGroups[GI].FGroupID;
    end;

  for I := 0 to High(FArguments) do
  begin
    A := FArguments[I];
    if A.FHelpSuppressed or (Length(A.Names) = 0) then Continue;
    if A.Optional then
    begin
      if IsCustomGroup(A.FGroupID) then Continue;
      OptNames := AppendString(OptNames, FormatOptionInvocation(A));
      OptHelps := AppendString(OptHelps, A.HelpText);
    end
    else
    begin
      PosNames := AppendString(PosNames, FormatArgName(A)); PosHelps := AppendString(PosHelps, A.HelpText);
    end;
  end;

  SubAggregate := '';
  if FSubparsers <> nil then
  begin
    if FSubparsers.FMetavar <> '' then SubAggregate := FSubparsers.FMetavar
    else
    begin
      SubAggregate := '{';
      for J := 0 to High(FSubparsers.FNames) do
      begin
        if J > 0 then SubAggregate := SubAggregate + ',';
        SubAggregate := SubAggregate + FSubparsers.FNames[J];
        for K := 0 to High(FSubparsers.FAliases[J]) do
          SubAggregate := SubAggregate + ',' + FSubparsers.FAliases[J][K];
      end;
      SubAggregate := SubAggregate + '}';
    end;
    PosNames := AppendString(PosNames, SubAggregate); PosHelps := AppendString(PosHelps, FSubparsers.FHelp);
    for J := 0 to High(FSubparsers.FNames) do
    begin
      S := FSubparsers.FNames[J];
      if Length(FSubparsers.FAliases[J]) > 0 then S := S + ' (' + JoinStr(FSubparsers.FAliases[J], ', ') + ')';
      SubNames := AppendString(SubNames, S); SubHelps := AppendString(SubHelps, FSubparsers.FHelps[J]);
    end;
  end;

  ColWidth := 12;
  for I := 0 to High(PosNames) do begin
    Len := Length(PosNames[I]) + 2;
    if Len > ColWidth then ColWidth := Len;
  end;
  for I := 0 to High(OptNames) do begin
    Len := Length(OptNames[I]) + 2;
    if Len > ColWidth then ColWidth := Len;
  end;
  for I := 0 to High(FArguments) do
    if FArguments[I].Optional and IsCustomGroup(FArguments[I].FGroupID) and
       not FArguments[I].FHelpSuppressed then
    begin
      Len := Length(FormatOptionInvocation(FArguments[I])) + 2;
      if Len > ColWidth then ColWidth := Len;
    end;
  if ColWidth > 32 then ColWidth := 32;

  Result := FormatUsage; if FDescription <> '' then Result := Result + FDescription + #10 + #10;

  if Length(PosNames) > 0 then
  begin
    Result := Result + 'positional arguments:' + #10;
    for I := 0 to High(PosNames) do
    begin
      S := '  ' + PosNames[I]; if PosHelps[I] <> '' then
      begin
        while Length(S) < ColWidth + 2 do S := S + ' ';
        S := S + PosHelps[I];
      end;
      Result := Result + S + #10;
    end;
    for J := 0 to High(SubNames) do
    begin
      S := '    ' + SubNames[J]; if SubHelps[J] <> '' then
      begin
        while Length(S) < ColWidth + 2 do S := S + ' ';
        S := S + SubHelps[J];
      end;
      Result := Result + S + #10;
    end; Result := Result + #10;
  end;

  RenderOptionSection('options', '', OptNames, OptHelps);

  for GI := 0 to High(FGroups) do
    if not (FGroups[GI] is TMutuallyExclusiveGroup) and
       (GI <= High(FGroupTitles)) and (FGroupTitles[GI] <> '') then
    begin
      GID := FGroups[GI].FGroupID; GroupNames := nil; GroupHelps := nil;
      for I := 0 to High(FArguments) do
      begin
        A := FArguments[I];
        if A.Optional and (A.FGroupID = GID) and not A.FHelpSuppressed and (Length(A.Names) > 0) then
        begin
          GroupNames := AppendString(GroupNames, FormatOptionInvocation(A));
          GroupHelps := AppendString(GroupHelps, A.HelpText);
        end;
      end;
      if GI <= High(FGroupDescriptions) then S := FGroupDescriptions[GI] else S := '';
      RenderOptionSection(FGroupTitles[GI], S, GroupNames, GroupHelps);
    end;

  if FEpilog <> '' then Result := Result + FEpilog + #10 + #10;
end;

function TArgumentParser.FormatUsage: string;
begin
  if FUsage <> '' then Result := 'usage: ' + FUsage + #10 + #10
  else Result := 'usage: ' + BuildUsage + #10 + #10;
end;

function TArgumentParser.FormatHelp: string;
begin
  Result := BuildHelp;
  if (Length(Result) >= 2) and (Result[Length(Result)] = #10) and
     (Result[Length(Result) - 1] = #10) then
    SetLength(Result, Length(Result) - 1);   { CPython trailing single newline }
end;
procedure TArgumentParser.PrintUsage;
begin
  Write(FormatUsage);
end;
procedure TArgumentParser.PrintHelp;
begin
  Write(FormatHelp);
end;

{ ---- conversion + defaults + output ---- }

function TArgumentParser.ConvertValue(A: TArgument; const Value: string): string;
var I64: Int64; D: Double; I: Integer; Choices: string;
begin
  Result := Value;
  case A.ArgType of
    atInteger:
      begin
        if not TryStrToInt64(CleanNumericUnderscores(Trim(Value)), I64) then
          raise EArgumentTypeError.CreateFmt('argument %s: invalid int value: %s',
            [DisplayName(A), Quote(Value)]);
        Result := IntToStr(I64);
      end;
    atDouble:
      begin
        if not ParseDoubleValue(Value, D) then
          raise EArgumentTypeError.CreateFmt('argument %s: invalid float value: %s',
            [DisplayName(A), Quote(Value)]);
      end;
    atString: ;
  end;
  if Length(A.Choices) > 0 then
  begin
    if not ContainsStr(A.Choices, Result) then
    begin
      Choices := '';
      for I := 0 to High(A.Choices) do
      begin
        if I > 0 then Choices := Choices + ', ';
        Choices := Choices + A.Choices[I];
      end;
      raise EArgumentTypeError.CreateFmt(
        'argument %s: invalid choice: %s (choose from %s)',
        [DisplayName(A), Quote(Value), Choices]);
    end;
  end;
end;

function TArgumentParser.ConvertValues(A: TArgument; const Values: array of string): TStringArray;
var I: Integer;
begin
  Result := nil; SetLength(Result, Length(Values));
  for I := 0 to High(Values) do Result[I] := ConvertValue(A, Values[I]);
end;

procedure TArgumentParser.InitDefault(A: TArgument; var Output: TParsedArguments);
var V: TStringArray;
begin
  V := nil;
  if A.FDefaultSuppress then
  begin
    Output.Put(A.Dest, [], False, False);
    Exit;
  end;
  case A.Action of
    aaStoreTrue:
      if A.FDefaultSet then V := Strings([A.FDefaultValue]) else V := Strings(['false']);
    aaStoreFalse:
      if A.FDefaultSet then V := Strings([A.FDefaultValue]) else V := Strings(['true']);
    aaCount:
      if A.FDefaultSet then V := Strings([A.FDefaultValue]) else V := Strings(['0']);
    aaBooleanOptional:
      if A.FDefaultSet then V := Strings([A.FDefaultValue]) else V := Strings(['false']);
    aaAppend, aaAppendConst, aaExtend:
      if A.FDefaultSet then
      begin
        if Length(A.FDefaultValues) > 0 then V := CopyStrings(A.FDefaultValues)
        else if A.FDefaultValue <> '' then V := Strings([A.FDefaultValue]);
      end;
    aaStoreConst:
      if A.FDefaultSet then V := Strings([A.FDefaultValue]);
  else
    if A.FDefaultSet then
    begin
      if (A.Nargs in [anZeroOrMore, anOneOrMore, anCount, anRemainder]) and
         (Length(A.FDefaultValues) > 0) then V := CopyStrings(A.FDefaultValues)
      else if A.FDefaultValue <> '' then V := Strings([A.FDefaultValue])
      else if A.Nargs = anZeroOrMore then V := nil;
    end;
  end;
  Output.Put(A.Dest, V, True, False);
end;

procedure TArgumentParser.CheckMutualExclusion(A: TArgument; var Output: TParsedArguments);
var I: Integer; GID: Integer;
begin
  GID := A.FExclusiveGroupID; if GID < 0 then Exit;
  for I := 0 to High(FArguments) do
    if (FArguments[I].FExclusiveGroupID = GID) and (FArguments[I] <> A) and
       Output.IsSet(FArguments[I].Dest) then
      raise EArgParseError.CreateFmt('argument %s: not allowed with argument %s',
        [DisplayName(A), DisplayName(FArguments[I])]);
end;

procedure TArgumentParser.CheckRequired(var Output: TParsedArguments);
var
  I, J, GID: Integer; A: TArgument; Missing, ShownNames: TStringArray;
  Name, ShownName: string; AnyInGroup: Boolean;
begin
  Missing := nil;
  for I := 0 to High(FArguments) do
  begin
    A := FArguments[I]; if Length(A.Names) = 0 then Continue;
    if not A.Required then Continue;
    if A.FExclusiveGroupID >= 0 then Continue;   { group checked separately }
    if not Output.IsSet(A.Dest) then
    begin
      if A.Optional then Name := A.Names[0] else Name := A.Dest;
      Missing := AppendString(Missing, Name);
    end;
  end;

  for GID := 0 to High(FExclusiveGroups) do
    if FExclusiveGroups[GID].FRequired then
    begin
      AnyInGroup := False; ShownNames := nil;
      for J := 0 to High(FArguments) do
        if FArguments[J].FExclusiveGroupID = FExclusiveGroups[GID].FExclusiveGroupID then
        begin
          if Length(FArguments[J].Names) > 0 then
            ShownNames := AppendString(ShownNames, FArguments[J].Names[0])
          else ShownNames := AppendString(ShownNames, FArguments[J].Dest);
          if Output.IsSet(FArguments[J].Dest) then AnyInGroup := True;
        end;
      if not AnyInGroup then
      begin
        ShownName := JoinStr(ShownNames, '/');
        if ShownName <> '' then Missing := AppendString(Missing, ShownName);
      end;
    end;

  if Length(Missing) > 0 then
    raise EArgParseError.CreateFmt('the following arguments are required: %s',
      [JoinStr(Missing, ', ')]);
end;

{ ---- scanner ---- }

procedure TArgumentParser.ParseSimpleArgs(const ArgList: TStringArray;
  var Output: TParsedArguments; out Unknown: TStringArray);
var
  I, J, K, PosIndex, Remaining, Reserved, Take: Integer;
  Tok, NameTok, InlineValue: string;
  HasInline, StopOptions, NoForm, FoundNo: Boolean;
  A, Target: TArgument; Values, Existing, PosTokens: TStringArray;
  UnknownTokens: TStringArray;
  PosArgs: array of TArgument; CurrentCount: Integer;
  MatchedName: string;
  ShortName, ShortRest: string;
  HandledShort: Boolean;

  procedure PutOutput(A: TArgument; const Vals: array of string; Convert: Boolean);
  var C: TStringArray;
  begin
    CheckMutualExclusion(A, Output);
    C := nil;
    if Convert then C := ConvertValues(A, Vals)
    else C := CopyStrings(Vals);
    case A.Action of
      aaAppend:
        begin
          Existing := Output.GetList(A.Dest);
          C := ConcatStrings(Existing, C);
          Output.Put(A.Dest, C, True, True);
        end;
      aaExtend:
        begin
          Existing := Output.GetList(A.Dest);
          C := ConcatStrings(Existing, C);
          Output.Put(A.Dest, C, True, True);
        end;
      aaAppendConst:
        Output.Put(A.Dest, C, True, True);   { C already contains full list }
      aaCount, aaStoreTrue, aaStoreFalse, aaBooleanOptional, aaStoreConst,
      aaStore, aaHelp, aaVersion:
        Output.Put(A.Dest, C, True, True);
    end;
    if A.Action = aaStore then Output.Put(A.Dest, C, True, True);
  end;

  function RemainingMinimumAfter(PosIdx: Integer): Integer;
  var X: Integer;
  begin
    Result := 0;
    for X := PosIdx + 1 to High(PosArgs) do
      case PosArgs[X].Nargs of
        anOne: Inc(Result, 1);
        anOneOrMore: Inc(Result, 1);
        anCount: Inc(Result, PosArgs[X].NargsCount);
      end;
  end;

  function OptLike(const S: string): Boolean;
  begin
    Result := IsOptionLike(S, FPrefixChars);
  end;

  function ApplyFlag(Opt: TArgument; const Vals: array of string; ConvertFlag: Boolean): Boolean;
  begin
    PutOutput(Opt, Vals, ConvertFlag); Result := True;
  end;

begin
  UnknownTokens := nil; PosTokens := nil; StopOptions := False;
  PosArgs := nil;
  for I := 0 to High(FArguments) do
    if (not FArguments[I].Optional) and (Length(FArguments[I].Names) > 0) then
    begin
      SetLength(PosArgs, Length(PosArgs) + 1); PosArgs[High(PosArgs)] := FArguments[I];
    end;

  for I := 0 to High(FArguments) do
    if Length(FArguments[I].Names) > 0 then
    begin
      if not Output.Has(FArguments[I].Dest) then InitDefault(FArguments[I], Output);
    end
    else if FArguments[I].FDefaultSet then
      Output.Put(FArguments[I].Dest, Strings([FArguments[I].FDefaultValue]), True, False);

  { scan }
  I := 0;
  while I <= High(ArgList) do
  begin
    Tok := ArgList[I];
    if StopOptions then begin
      PosTokens := AppendString(PosTokens, Tok);
      Inc(I);
      Continue;
    end;
    if Tok = '--' then begin
      StopOptions := True;
      Inc(I);
      Continue;
    end;

    if OptLike(Tok) then
    begin
      { long `=` inline }
      HasInline := False; NameTok := Tok; InlineValue := '';
      SplitInlineValue(Tok, NameTok, InlineValue, HasInline);
      Target := FindOption(NameTok); NoForm := False; FoundNo := False;

      { BooleanOptionalAction `--no-x` }
      if Target = nil then
      begin
        for J := 0 to High(FArguments) do
          if FArguments[J].Action = aaBooleanOptional then
            for K := 0 to High(FArguments[J].Names) do
              if (Length(FArguments[J].Names[K]) > 2) and
                 (FArguments[J].Names[K][1] = FPrefixChars[1]) and
                 (FArguments[J].Names[K][2] = FPrefixChars[1]) then
              begin
                MatchedName := BoolNoName(FArguments[J].Names[K], FPrefixChars);
                if MatchedName = NameTok then
                begin
                  Target := FArguments[J];
                  NoForm := True;
                  FoundNo := True;
                  Break;
                end;
              end;
          { FPC can't `if FoundNo then Break` outside inner cleanly; check }
        if FoundNo then ;
      end;

      if Target = nil then Target := FindPrefixedMatch(NameTok);
      if (Target = nil) and HasInline then Target := FindPrefixedMatch(NameTok);

      if Target <> nil then
      begin
        case Target.Action of
          aaStoreTrue:
            begin
              if HasInline then raise EArgParseError.CreateFmt(
                'argument %s: ignored explicit argument %s', [DisplayName(Target), Quote(InlineValue)]);
              ApplyFlag(Target, ['true'], False);
            end;
          aaStoreFalse:
            begin
              if HasInline then raise EArgParseError.CreateFmt(
                'argument %s: ignored explicit argument %s', [DisplayName(Target), Quote(InlineValue)]);
              ApplyFlag(Target, ['false'], False);
            end;
          aaBooleanOptional:
            begin
              if HasInline then raise EArgParseError.CreateFmt(
                'argument %s: ignored explicit argument %s', [DisplayName(Target), Quote(InlineValue)]);
              if NoForm then ApplyFlag(Target, ['false'], False)
              else ApplyFlag(Target, ['true'], False);
            end;
          aaStoreConst:
            begin
              if HasInline then raise EArgParseError.CreateFmt(
                'argument %s: ignored explicit argument %s', [DisplayName(Target), Quote(InlineValue)]);
              if Target.FConstSet then ApplyFlag(Target, [Target.ConstValue], False)
              else ApplyFlag(Target, [], False);
            end;
          aaAppendConst:
            begin
              if HasInline then raise EArgParseError.CreateFmt(
                'argument %s: ignored explicit argument %s', [DisplayName(Target), Quote(InlineValue)]);
              Existing := Output.GetList(Target.Dest);
              if Target.FConstSet then
              begin
                SetLength(Existing, Length(Existing) + 1); Existing[High(Existing)] := Target.ConstValue;
              end;
              CheckMutualExclusion(Target, Output);   { output not yet changed; fine }
              Output.Put(Target.Dest, Existing, True, True);
            end;
          aaCount:
            begin
              if HasInline then raise EArgParseError.CreateFmt(
                'argument %s: ignored explicit argument %s', [DisplayName(Target), Quote(InlineValue)]);
              CurrentCount := Output.GetInteger(Target.Dest, 0);
              CheckMutualExclusion(Target, Output);
              Output.Put(Target.Dest, Strings([IntToStr(CurrentCount + 1)]), True, True);
            end;
          aaHelp: raise EArgParseHelp.Create(FormatHelp);
          aaVersion: raise EArgParseVersion.Create(Target.VersionText);
          aaStore, aaAppend, aaExtend:
            begin
              Values := nil;
              case Target.Nargs of
                anOne:
                  if HasInline then Values := Strings([InlineValue])
                  else begin
                    if I + 1 > High(ArgList) then raise EArgParseError.CreateFmt(
                      'argument %s: expected one argument', [DisplayName(Target)]);
                    Values := Strings([ArgList[I + 1]]); Inc(I);
                  end;
                anOptional:
                  begin
                    if HasInline then Values := Strings([InlineValue])
                    else if (I + 1 <= High(ArgList)) and not OptLike(ArgList[I + 1]) then
                    begin Values := Strings([ArgList[I + 1]]); Inc(I); end
                    else if Target.FConstSet then Values := Strings([Target.ConstValue])
                    else Values := nil;
                  end;
                anZeroOrMore:
                  begin
                    if HasInline then Values := Strings([InlineValue])
                    else
                    begin
                      while (I + 1 <= High(ArgList)) and not OptLike(ArgList[I + 1]) do
                      begin
                        Inc(I);
                        Values := AppendString(Values, ArgList[I]);
                      end;
                    end;
                  end;
                anOneOrMore:
                  begin
                    if HasInline then Values := Strings([InlineValue])
                    else
                    begin
                      while (I + 1 <= High(ArgList)) and not OptLike(ArgList[I + 1]) do
                      begin
                        Inc(I);
                        Values := AppendString(Values, ArgList[I]);
                      end;
                    end;
                    if Length(Values) = 0 then raise EArgParseError.CreateFmt(
                      'argument %s: expected at least one argument', [DisplayName(Target)]);
                  end;
                anCount:
                  begin
                    if HasInline then Values := Strings([InlineValue]);
                    while Length(Values) < Target.NargsCount do
                    begin
                      if I + 1 > High(ArgList) then raise EArgParseError.CreateFmt(
                        'argument %s: expected %d argument(s)', [DisplayName(Target), Target.NargsCount]);
                      Inc(I); Values := AppendString(Values, ArgList[I]);
                    end;
                  end;
                anRemainder:
                  begin
                    if HasInline then Values := Strings([InlineValue]);
                    while I + 1 <= High(ArgList) do begin
                      Inc(I);
                      Values := AppendString(Values, ArgList[I]);
                    end;
                  end;
              end;
              PutOutput(Target, Values, True);
            end;
        end;
      end
      else
      begin
        HandledShort := False;
        { short clusters + attached value forms reached because no exact
          long/short alias or long abbreviation matched. }
        if (Length(Tok) > 1) and (Pos(Tok[1], FPrefixChars) > 0) then
        begin
          ShortName := Copy(Tok, 1, 2);
          Target := FindOption(ShortName);
          ShortRest := '';
          if Length(Tok) > 2 then ShortRest := Copy(Tok, 3, Length(Tok));

          if (Target <> nil) and (ShortRest <> '') and
             (Target.Action in [aaStore, aaAppend, aaExtend]) then
          begin
            if ShortRest[1] = '=' then Delete(ShortRest, 1, 1);
            case Target.Nargs of
              anOne:
                begin
                  PutOutput(Target, Strings([ShortRest]), True);
                  HandledShort := True;
                end;
              anOptional, anZeroOrMore, anOneOrMore:
                begin
                  PutOutput(Target, Strings([ShortRest]), True);
                  HandledShort := True;
                end;
              anCount:
                begin
                  Values := Strings([ShortRest]);
                  while Length(Values) < Target.NargsCount do
                  begin
                    if I + 1 > High(ArgList) then raise EArgParseError.CreateFmt(
                      'argument %s: expected %d argument(s)', [DisplayName(Target), Target.NargsCount]);
                    Inc(I); Values := AppendString(Values, ArgList[I]);
                  end;
                  PutOutput(Target, Values, True); HandledShort := True;
                end;
            end;
          end;

          if not HandledShort and (ShortRest <> '') then
          begin
            { cluster of no-value flags, e.g. -abc }
            J := 2; K := Length(Tok); HandledShort := K >= 3;
            while J <= K do
            begin
              ShortName := Copy(Tok, 1, 1) + Tok[J];
              Target := FindOption(ShortName);
              if Target = nil then begin
                HandledShort := False;
                Break;
              end;
              case Target.Action of
                aaStoreTrue: PutOutput(Target, ['true'], False);
                aaStoreFalse: PutOutput(Target, ['false'], False);
                aaCount:
                  begin
                    CurrentCount := Output.GetInteger(Target.Dest, 0);
                    CheckMutualExclusion(Target, Output);
                    Output.Put(Target.Dest, Strings([IntToStr(CurrentCount + 1)]), True, True);
                  end;
                aaBooleanOptional: PutOutput(Target, ['true'], False);
                aaStoreConst:
                  if Target.FConstSet then PutOutput(Target, [Target.ConstValue], False);
                aaAppendConst:
                  begin
                    Existing := Output.GetList(Target.Dest);
                    if Target.FConstSet then
                    begin
                      SetLength(Existing, Length(Existing) + 1);
                      Existing[High(Existing)] := Target.ConstValue;
                    end;
                    CheckMutualExclusion(Target, Output); Output.Put(Target.Dest, Existing, True, True);
                  end;
              else begin
                HandledShort := False;
                Break;
              end;
              end;
              Inc(J);
            end;
          end;
        end;
        if not HandledShort then UnknownTokens := AppendString(UnknownTokens, Tok);
      end;
      Inc(I); Continue;
    end;

    { REMAINDER receives all remaining tokens verbatim once reached. }
    if (Length(PosTokens) < Length(PosArgs)) and
       (PosArgs[Length(PosTokens)].Nargs = anRemainder) then
    begin
      PosTokens := AppendString(PosTokens, Tok); Inc(I);
      while I <= High(ArgList) do
      begin
        PosTokens := AppendString(PosTokens, ArgList[I]);
        Inc(I);
      end;
      Break;
    end
    else
      PosTokens := AppendString(PosTokens, Tok); Inc(I);
  end;

  { positional matching }
  PosIndex := 0;
  for J := 0 to High(PosArgs) do
  begin
    A := PosArgs[J]; Remaining := Length(PosTokens) - PosIndex; Reserved := RemainingMinimumAfter(J);
    case A.Nargs of
      anOne:
        begin
          if Remaining - Reserved < 1 then
            raise EArgParseError.CreateFmt('the following arguments are required: %s', [A.Dest]);
          PutOutput(A, [PosTokens[PosIndex]], True); Inc(PosIndex);
        end;
      anOptional:
        begin
          if Remaining - Reserved >= 1 then
          begin
            PutOutput(A, [PosTokens[PosIndex]], True);
            Inc(PosIndex);
          end;
        end;
      anZeroOrMore:
        begin
          Take := Remaining - Reserved; if Take < 0 then Take := 0;
          Values := nil; for K := 1 to Take do begin
            Values := AppendString(Values, PosTokens[PosIndex]);
            Inc(PosIndex);
          end;
          if Length(Values) > 0 then PutOutput(A, Values, True)
          else if not A.FDefaultSet and not A.FDefaultSuppress then Output.Put(A.Dest, [], True, True);
          { no args + default leaves initialized default }
        end;
      anOneOrMore:
        begin
          Take := Remaining - Reserved; if Take < 1 then
            raise EArgParseError.CreateFmt('the following arguments are required: %s', [A.Dest]);
          Values := nil; for K := 1 to Take do begin
            Values := AppendString(Values, PosTokens[PosIndex]);
            Inc(PosIndex);
          end;
          PutOutput(A, Values, True);
        end;
      anCount:
        begin
          if Remaining - Reserved < A.NargsCount then
            raise EArgParseError.CreateFmt('the following arguments are required: %s', [A.Dest]);
          Values := nil; for K := 1 to A.NargsCount do begin
            Values := AppendString(Values, PosTokens[PosIndex]);
            Inc(PosIndex);
          end;
          PutOutput(A, Values, True);
        end;
      anRemainder:
        begin
          Values := nil; while PosIndex <= High(PosTokens) do begin
            Values := AppendString(Values, PosTokens[PosIndex]);
            Inc(PosIndex);
          end;
          PutOutput(A, Values, True);
        end;
    end;
  end;

  while PosIndex <= High(PosTokens) do
  begin
    UnknownTokens := AppendString(UnknownTokens, PosTokens[PosIndex]);
    Inc(PosIndex);
  end;

  Unknown := UnknownTokens;
  CheckRequired(Output);
end;

{ ---- subparsers ---- }

function TArgumentParser.ParseSubparsers(const ArgList: TStringArray;
  var Output: TParsedArguments; out Unknown: TStringArray): Boolean;
var
  I, J, K, CmdPos: Integer; CmdName: string;
  Before, Rest, UnknownBefore, UnknownAfter: TStringArray; Child: TArgumentParser;
  ChildOutput: TParsedArguments; StopOptions: Boolean;
begin
  Result := False; Unknown := nil; if FSubparsers = nil then Exit;
  CmdPos := -1; CmdName := ''; Child := nil; StopOptions := False;

  for I := 0 to High(ArgList) do
  begin
    if ArgList[I] = '--' then begin
      StopOptions := True;
      Continue;
    end;
    if not StopOptions and IsOptionLike(ArgList[I], FPrefixChars) then
      Continue;   { conservative optional scan }
    for J := 0 to High(FSubparsers.FNames) do
    begin
      if ArgList[I] = FSubparsers.FNames[J] then
      begin
        CmdPos := I;
        CmdName := FSubparsers.FNames[J];
        Child := FSubparsers.FParsers[J];
        Break;
      end;
      for K := 0 to High(FSubparsers.FAliases[J]) do
        if ArgList[I] = FSubparsers.FAliases[J][K] then
        begin
          CmdPos := I;
          CmdName := FSubparsers.FNames[J];
          Child := FSubparsers.FParsers[J];
          Break;
        end;
      if CmdPos >= 0 then Break;
    end;
    if CmdPos >= 0 then Break;
  end;

  if CmdPos < 0 then
  begin
    if FSubparsers.FRequired then
      raise EArgParseError.CreateFmt('the following arguments are required: %s',
        [FSubparsers.FDest]);   { dest may be empty; error text simplified }
    ParseSimpleArgs(ArgList, Output, Unknown); Result := True; Exit;
  end;

  Before := nil; SetLength(Before, CmdPos); for I := 0 to CmdPos - 1 do Before[I] := ArgList[I];
  Rest := nil; SetLength(Rest, Length(ArgList) - CmdPos - 1);
  for I := CmdPos + 1 to High(ArgList) do Rest[I - CmdPos - 1] := ArgList[I];

  ParseSimpleArgs(Before, Output, UnknownBefore);   { would check required prematurely }
  if FSubparsers.FDest <> '' then Output.Put(FSubparsers.FDest, [CmdName], True, True);

  ChildOutput := nil;
  try
    ChildOutput := Child.ParseKnownArgs(Rest); UnknownAfter := ChildOutput.Unknown;
    ChildOutput.Unknown := nil; Output.MergeFrom(ChildOutput);   { preserve child output; unknown combined below }
  finally ChildOutput.Free; end;

  Unknown := ConcatStrings(UnknownBefore, UnknownAfter); Result := True;
end;

function TArgumentParser.ParseKnownArgs(const ArgList: TStringArray): TParsedArguments;
var Unknown: TStringArray;
begin
  Result := TParsedArguments.Create; Result.Clear;
  try
    if FSubparsers <> nil then
    begin
      if ParseSubparsers(ArgList, Result, Unknown) then
      begin
        Result.Unknown := Unknown;
        Exit;
      end;
    end;
    ParseSimpleArgs(ArgList, Result, Unknown); Result.Unknown := Unknown;
  except Result.Free; raise; end;
end;

function TArgumentParser.ParseArgs(const ArgList: TStringArray): TParsedArguments;
var P: TParsedArguments;
begin
  P := ParseKnownArgs(ArgList);
  try
    if Length(P.Unknown) > 0 then
      raise EArgParseError.CreateFmt('unrecognized arguments: %s', [JoinStr(P.Unknown, ' ')]);
    Result := P;
  except P.Free; raise; end;
end;

function TArgumentParser.ParseArgsNoArgs: TParsedArguments;
var A: TStringArray; I: Integer;
begin
  A := nil; SetLength(A, ParamCount); for I := 1 to ParamCount do A[I - 1] := ParamStr(I);
  Result := ParseArgs(A);
end;

function TArgumentParser.ParseArgsOrExit(const ArgList: TStringArray): TParsedArguments;
begin
  try Result := ParseArgs(ArgList);
  except
    on H: EArgParseHelp do begin
      WriteLn(H.Message);
      Halt(0);
    end;
    on V: EArgParseVersion do begin
      WriteLn(V.Message);
      Halt(0);
    end;
    on E: EArgParseError do
    begin
      { CPython prints usage + error to stderr; help/version go to stdout. }
      Write(ErrOutput, FormatUsage);
      WriteLn(ErrOutput, FProg + ': error: ' + E.Message);
      Halt(2);
    end;
  end;
end;

end.
