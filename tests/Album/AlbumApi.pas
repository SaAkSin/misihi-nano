{ What the tests call through the units that Misihi.Stubs makes }
unit AlbumApi;

interface

uses
  SysUtils;

type
  TColor = (coRed, coGreen, coBlue);

  TSize = record
    Width, Height: Integer;
  end;

  TNames = array of string;

  TPhoto = record
    Title: string;
    Size: TSize;
    Taken: TDateTime;
    Color: TColor;
    Tags: TNames;
    Sizes: TArray<TSize>;
    Data: TBytes;
  end;

  TPhotos = array of TPhoto;

  { All kinds of numbers }
  TNumbers = record
    A: ShortInt;
    B: Byte;
    C: SmallInt;
    D: Word;
    E: Integer;
    F: Cardinal;
    G: Int64;
    H: UInt64;
    I: Boolean;
    J: AnsiChar;
    K: Single;
    L: Double;
    M: Currency;
  end;

  IAlbum = interface
    function Thumbnail(const Photo: TBytes; Size: Integer = 200): TBytes;
    function Same(const Photos: TPhotos): TPhotos;
    function Negate(const Numbers: TNumbers): TNumbers;
    { The parameters that come back }
    procedure Turn(var Size: TSize; Times: Integer; out Text: string);
    function Join(const Names: TNames; const Between: UTF8String): UTF8String;
    procedure Nothing;
    procedure Fail(const Reason: string);
  end;

implementation

end.
