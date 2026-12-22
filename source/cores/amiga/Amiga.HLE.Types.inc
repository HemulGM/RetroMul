  // No host pointers: the kernel is serialized together with the guest CPU.
  THLEBlock = packed record
    Address, Size: Cardinal;
  end;

  THLETask = packed record
    CPU: TM68kState;
    Directory: ShortString;
    ErrorCode: Integer;
    Address, Stack, Signals, Allocated, WaitMask, WaitPort, Segment: Cardinal;
    Wake: UInt64;
    Priority: ShortInt;
    Forbid, Disable: Byte;
    Active, Owned: Boolean;
  end;

  THLEScript = packed record
    Path: ShortString;
    Line, Level, Skip: Integer;
  end;

  THLERamFile = packed record
    Name: ShortString;
    Address, Size: Cardinal;
    Directory: Boolean;
  end;

  THLEKernel = packed record
    Blocks: array[0..511] of THLEBlock;
    Tasks: array[0..15] of THLETask;
    Scripts: array[0..7] of THLEScript;
    Names, Values: array[0..31] of ShortString;
    Search: ShortString;
    RamFiles: array[0..31] of THLERamFile;
    Writable: array[0..7] of Boolean;
    Current, Depth, BlockCount, ReturnCode: Integer;
    Command, StackSize, CommandStack, Screen, Window, CopperList: Cardinal;
    ConsoleX, ConsoleY: Word;
    UnknownVector, Unsupported, FailAt: Word;
    MissingCommand: ShortString;
    Locks: array[0..15] of ShortString;
    LockAddr: array[0..15] of Cardinal;
    Switch, Running, Idle: Boolean;
    OldButtons, MouseX, MouseY, Key: Byte;
    Events: array[0..31] of Cardinal;
    Handlers: array[0..7] of Cardinal;
    Workbench, InputTask: Cardinal;
    Server: array[0..13, 0..7] of Cardinal;
    ServiceBit, ServiceIndex: array[1..6] of Byte;
  end;
