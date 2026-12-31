{ Answers the module Report from a SQLite database. This is the only query that a module can
  make: it gives a number, and the text of the query stays here.

  It needs the library of SQLite (libsqlite3) on the computer. }
unit OrdersDb;

interface

uses
  SysUtils, OrdersHostApi;

type
  TOrdersDb = class(TInterfacedObject, IOrders)
  private
    FFileName: string;
  public
    constructor Create(const FileName: string);
    function Find(CustomerId, Count: Integer): TOrders;
  end;

{ A new database with some orders, to try it }
procedure MakeSample(const FileName: string);

implementation

uses
  SQLDB, SQLite3Conn, SQLite3Dyn, Misihi.Callbacks;

type
  TDatabase = class
    Connection: TSQLite3Connection;
    Transaction: TSQLTransaction;
    Query: TSQLQuery;
    constructor Create(const FileName: string; Flags: TSQLiteOpenFlags);
    destructor Destroy; override;
  end;

constructor TDatabase.Create(const FileName: string; Flags: TSQLiteOpenFlags);
begin
  inherited Create;
  Connection := TSQLite3Connection.Create(nil);
  Transaction := TSQLTransaction.Create(nil);
  Query := TSQLQuery.Create(nil);
  Connection.DatabaseName := FileName;
  Connection.OpenFlags := Flags;
  Connection.Transaction := Transaction;
  Query.Database := Connection;
end;

destructor TDatabase.Destroy;
begin
  Query.Free;
  Transaction.Free;
  Connection.Free;
  inherited Destroy;
end;

constructor TOrdersDb.Create(const FileName: string);
begin
  inherited Create;
  FFileName := FileName;
end;

{ Each call has a thread of its own, and so a connection of its own. }
function TOrdersDb.Find(CustomerId, Count: Integer): TOrders;
var
  Db: TDatabase;
begin
  { The module may send anything. ECallback is for it to read; other errors stay here. }
  if CustomerId < 1 then
    raise ECallback.Create('There is no such customer.');
  if (Count < 1) or (Count > 1000) then
    raise ECallback.Create('Count is 1 to 1000.');
  Result := nil;
  Db := TDatabase.Create(FFileName, [sofReadOnly]);
  try
    Db.Query.SQL.Text := 'SELECT id, item, amount FROM orders WHERE customer = :customer ORDER BY id DESC LIMIT :count';
    Db.Query.ParamByName('customer').AsInteger := CustomerId;
    Db.Query.ParamByName('count').AsInteger := Count;
    Db.Query.Open;
    while not Db.Query.EOF do
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Id := Db.Query.FieldByName('id').AsLargeInt;
      Result[High(Result)].Item := Db.Query.FieldByName('item').AsString;
      { In cents, as SQLite has no exact fractions }
      Result[High(Result)].Amount := Db.Query.FieldByName('amount').AsLargeInt / 100;
      Db.Query.Next;
    end;
  finally
    Db.Free;
  end;
end;

procedure MakeSample(const FileName: string);
var
  Db: TDatabase;
begin
  DeleteFile(FileName);
  Db := TDatabase.Create(FileName, [sofReadWrite, sofCreate]);
  try
    Db.Connection.Open;
    Db.Connection.ExecuteDirect('CREATE TABLE orders (id INTEGER PRIMARY KEY, customer INTEGER, item TEXT, amount INTEGER)');
    Db.Connection.ExecuteDirect('INSERT INTO orders (customer, item, amount) VALUES ' +
      '(17, ''연필'', 1250), (17, ''공책'', 3000), (18, ''지우개'', 500), (17, ''가방'', 45075)');
    Db.Transaction.Commit;
  finally
    Db.Free;
  end;
end;

{$ifdef LINUX}
initialization
  { The name without a number is only there with the files for C programs. }
  SQLiteDefaultLibrary := 'libsqlite3.so.0';
{$endif}
end.
