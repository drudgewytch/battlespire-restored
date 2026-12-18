// Battlespire Restored installer: pure helper functions for the [Code] section (no wizard, no files touched).
// Included by installer.iss.

// ---------- the converter's JSON lines (bsre.release: ASCII, json.dumps' ", " and ": " separators) ----------

// The text of a JSON string body (between the quotes), escapes decoded (\uXXXX included: other letters come escaped).
function JsonUnescape(const S: String): String;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    C := S[I];
    if (C = '\') and (I < Length(S)) then
    begin
      I := I + 1;
      C := S[I];
      case C of
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
        'b': Result := Result + #8;
        'f': Result := Result + #12;
        'u':
          begin
            Result := Result + Chr(StrToIntDef('$' + Copy(S, I + 1, 4), 63));
            I := I + 4;
          end;
      else
        Result := Result + C;
      end;
    end
    else
      Result := Result + C;
    I := I + 1;
  end;
end;

// Where the value of "Key" starts in a flat JSON object (0 when the key is not there).
function JsonValueAt(const Obj, Key: String): Integer;
begin
  Result := Pos('"' + Key + '": ', Obj);
  if Result > 0 then
    Result := Result + Length(Key) + 4;
end;

function JsonHas(const Obj, Key: String): Boolean;
begin
  Result := JsonValueAt(Obj, Key) > 0;
end;

// A string value ('' when missing or not a string).
function JsonStr(const Obj, Key: String): String;
var
  P, I: Integer;
begin
  Result := '';
  P := JsonValueAt(Obj, Key);
  if (P = 0) or (P > Length(Obj)) or (Obj[P] <> '"') then
    Exit;
  I := P + 1;
  while (I <= Length(Obj)) and (Obj[I] <> '"') do
  begin
    if Obj[I] = '\' then
      I := I + 1;
    I := I + 1;
  end;
  Result := JsonUnescape(Copy(Obj, P + 1, I - P - 1));
end;

function JsonTrue(const Obj, Key: String): Boolean;
var
  P: Integer;
begin
  P := JsonValueAt(Obj, Key);
  Result := (P > 0) and (Copy(Obj, P, 4) = 'true');
end;

function JsonNull(const Obj, Key: String): Boolean;
var
  P: Integer;
begin
  P := JsonValueAt(Obj, Key);
  Result := (P > 0) and (Copy(Obj, P, 4) = 'null');
end;

// An integer value (Default when missing).
function JsonInt(const Obj, Key: String; const Default: Integer): Integer;
var
  P, I: Integer;
begin
  Result := Default;
  P := JsonValueAt(Obj, Key);
  if P = 0 then
    Exit;
  I := P;
  if (I <= Length(Obj)) and (Obj[I] = '-') then
    I := I + 1;
  while (I <= Length(Obj)) and (Obj[I] >= '0') and (Obj[I] <= '9') do
    I := I + 1;
  Result := StrToIntDef(Copy(Obj, P, I - P), Default);
end;

// A number from 0 to 1 ("done": 0.3125) in thousandths (312); 0 when missing.
function JsonPermille(const Obj, Key: String): Integer;
var
  P, I, Digits: Integer;
begin
  Result := 0;
  P := JsonValueAt(Obj, Key);
  if P = 0 then
    Exit;
  I := P;
  while (I <= Length(Obj)) and (Obj[I] >= '0') and (Obj[I] <= '9') do
  begin
    Result := Result * 10 + Ord(Obj[I]) - Ord('0');
    I := I + 1;
  end;
  Result := Result * 1000;
  if (I <= Length(Obj)) and (Obj[I] = '.') then
  begin
    I := I + 1;
    Digits := 100;
    while (I <= Length(Obj)) and (Obj[I] >= '0') and (Obj[I] <= '9') do
    begin
      Result := Result + (Ord(Obj[I]) - Ord('0')) * Digits;
      Digits := Digits div 10;
      I := I + 1;
    end;
  end;
  if Result > 1000 then
    Result := 1000;
end;

// The top-level objects of a JSON array ('[{...}, {...}]'), each as its own text; strings are skipped whole.
function JsonObjects(const S: String): TArrayOfString;
var
  I, Depth, Start, N: Integer;
  InStr: Boolean;
begin
  SetArrayLength(Result, 0);
  Depth := 0;
  Start := 0;
  N := 0;
  InStr := False;
  I := 1;
  while I <= Length(S) do
  begin
    if InStr then
    begin
      if S[I] = '\' then
        I := I + 1
      else if S[I] = '"' then
        InStr := False;
    end
    else if S[I] = '"' then
      InStr := True
    else if S[I] = '{' then
    begin
      if Depth = 0 then
        Start := I;
      Depth := Depth + 1;
    end
    else if S[I] = '}' then
    begin
      Depth := Depth - 1;
      if Depth = 0 then
      begin
        SetArrayLength(Result, N + 1);
        Result[N] := Copy(S, Start, I - Start + 1);
        N := N + 1;
      end;
    end;
    I := I + 1;
  end;
end;

// The lines of a captured output as one text.
function JoinLines(const Lines: TArrayOfString): String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to GetArrayLength(Lines) - 1 do
    Result := Result + Lines[I] + #10;
end;

// ---------- command lines and the game's files ----------

// One command-line argument in quotes, as the C runtime reads it back (a trailing backslash doubled).
function QuoteArg(const S: String): String;
begin
  Result := S;
  if (Length(Result) > 0) and (Result[Length(Result)] = '\') then
    Result := Result + '\';
  Result := '"' + Result + '"';
end;

// A value as Godot's ConfigFile writes a String: in quotes, with \ and " escaped.
function GodotCfgString(const S: String): String;
begin
  Result := S;
  StringChangeEx(Result, '\', '\\', True);
  StringChangeEx(Result, '"', '\"', True);
  Result := '"' + Result + '"';
end;

// The location file's text exactly as the game writes it (data.gd set_data_dir: ConfigFile.save, "\n" line ends):
// the converted folder as Godot spells user paths (forward slashes), the install as the converter gave it.
function LocationCfgText(const DataDir, Install: String): String;
var
  D: String;
begin
  D := DataDir;
  StringChangeEx(D, '\', '/', True);
  Result := '[data]' + #10 + #10 + 'dir=' + GodotCfgString(D) + #10 + 'install=' + GodotCfgString(Install) + #10;
end;

// The "dir" value of a location file's text ('' when there is none), unescaped.
function LocationCfgDir(const Text: String): String;
var
  P, I: Integer;
begin
  Result := '';
  P := Pos(#10 + 'dir="', #10 + Text);
  if P = 0 then
    Exit;
  P := P + 5;
  I := P;
  while (I <= Length(Text)) and (Text[I] <> '"') do
  begin
    if Text[I] = '\' then
      I := I + 1;
    I := I + 1;
  end;
  Result := JsonUnescape(Copy(Text, P, I - P));
end;

// "data_version" of a manifest.json's text (json.dumps(indent=1)); -1 when it has none.
function ManifestDataVersion(const Text: String): Integer;
begin
  Result := JsonInt(Text, 'data_version', -1);
end;

// A step line's words for the progress page: "Step 7 of 16: levels" (talk_clips reads "talk clips").
function StepCaption(const StepLabel: String; const Step, Total: Integer): String;
var
  Words: String;
begin
  Words := StepLabel;
  StringChangeEx(Words, '_', ' ', True);
  Result := 'Step ' + IntToStr(Step) + ' of ' + IntToStr(Total) + ': ' + Words;
end;
