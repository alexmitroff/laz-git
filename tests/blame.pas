program Blame;

{$mode objfpc}{$H+}

uses
  SysUtils, LazGitBlame;

var
  Buffer, Line: string;
begin
  Buffer := '';
  while not EOF do
  begin
    ReadLn(Line);
    Buffer := Buffer + Line + #10;
  end;
  WriteLn(BlameLine(ParamStr(1), Buffer, StrToInt(ParamStr(2))));
end.
