unit RM.Styles;

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes, System.Variants,
  System.Generics.Collections, FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics,
  FMX.Dialogs, Core.Storage, Core.Platforms;

const
  ThemeAccentColor = $FFAC99F0;
  ThemeAccentTextColor = $FFB8A6FA;
  ThemeBackgroundColor = $FF191920;
  ThemePanelColor = $FF25252D;
  ThemeRaisedColor = $FF34343E;
  ThemeTextColor = $FFE9E8F1;
  ThemeSecondaryTextColor = $FFA9AAB9;

const
  PauseOnStartupDescription = 'Pause and open the menu when starting from a saved state. New games start immediately.';
  GBAEmulationModeDescription = 'Fast reduces CPU scheduling and background rendering overhead while preserving hardware timing.';
  GBEmulationModeDescription = 'Fast processes several hardware clocks together where timing allows.';
  NesEmulationModeDescription = 'Fast batches CPU instructions and scanline work where the cartridge allows it, and uses simpler audio filtering.';
  SnesEmulationModeDescription = 'Fast batches hardware clocks, sprite evaluation and Mode 7 rendering while preserving timing.';

type
  TFormStyles = class(TForm)
    StyleBookWinUI3: TStyleBook;
    Lang: TLang;
  private
    FCustomIndex: Integer;
    FSelectedLanguage: string;
    FTranslationKeys: TDictionary<string, Boolean>;
    FComplexTranslationKeys: TArray<string>;
    function OriginalTranslationKey(const Line: string): string;
  protected
    procedure Loaded; override;
  public
    destructor Destroy; override;
    function LoadTranslation(const Storage: IStorage; const FileName, Language: string): TStringList;
    procedure SaveTranslationTemplate(const Storage: IStorage; const FileName: string);
    procedure SetLanguage(const Language: string; const Translation: TStrings = nil);
    function TranslateKey(const Key: string): string;
    procedure RelocalizeUI(Root: TFmxObject; const PreviousLanguage: string);
    property SelectedLanguage: string read FSelectedLanguage;
  end;

function PlatformKindCaption(Kind: TPlatformKind; Plural: Boolean = False): string;

var
  FormStyles: TFormStyles;

implementation

uses
  System.TypInfo, FMX.Edit, FMX.ListBox, RM.Gamepad.Base, RM.Keyboard;

{$R *.fmx}

function PlatformKindCaption(Kind: TPlatformKind; Plural: Boolean): string;
const
  SingularNames: array[TPlatformKind] of string =
    ('Home console', 'Handheld console', 'Computer', 'Arcade system', 'Software platform');
  PluralNames: array[TPlatformKind] of string =
    ('Home consoles', 'Handheld consoles', 'Computers', 'Arcade systems', 'Software platforms');
begin
  if Plural then
    Result := PluralNames[Kind]
  else
    Result := SingularNames[Kind];
end;

function NormalizeLanguage(const Language: string): string;
begin
  var Code := Language.Trim.ToLower.Replace('_', '-');
  if (Code = 'ru') or Code.StartsWith('ru-') then
    Code := 'ru'
  else if (Code = 'pt') or Code.StartsWith('pt-') then
    Code := 'pt'
  else
    Code := 'en';
  Result := Code;
end;

destructor TFormStyles.Destroy;
begin
  FTranslationKeys.Free;
  inherited;
end;

// TStrings.Names splits at the first '='. Diagnostic keys such as PC=%s
// contain that character themselves, so use the longest known original key.
function TFormStyles.OriginalTranslationKey(const Line: string): string;
begin
  if FTranslationKeys = nil then
  begin
    FTranslationKeys := TDictionary<string, Boolean>.Create;
    for var Key in Lang.Original do
    begin
      FTranslationKeys.AddOrSetValue(Key, True);
      if Key.Contains('=') then
        FComplexTranslationKeys := FComplexTranslationKeys + [Key];
    end;
  end;
  Result := '';
  var Separator := Pos('=', Line);
  if Separator <= 1 then
    Exit;
  var Candidate := Copy(Line, 1, Separator - 1);
  if FTranslationKeys.ContainsKey(Candidate) then
    Result := Candidate;
  for var Key in FComplexTranslationKeys do
    if (Key.Length > Result.Length) and Line.StartsWith(Key + '=') then
      Result := Key;
end;

function TFormStyles.TranslateKey(const Key: string): string;
begin
  Result := Translate(Key);
  if not Key.Contains('=') then
    Exit;
  var Values := Lang.LangStr[Lang.Lang];
  if Values <> nil then
    for var Line in Values do
      if (OriginalTranslationKey(Line) = Key) and (Line.Length > Key.Length + 1) then
        Exit(Line.Substring(Key.Length + 1));
end;

function TFormStyles.LoadTranslation(const Storage: IStorage; const FileName, Language: string): TStringList;
const
  MaxTranslationSize = 8 * 1024 * 1024;
var
  Data: TBytes;
  Offset: Integer;

  procedure InvalidFile;
  begin
    raise EConvertError.Create(Translate('Invalid translation file. Use UTF-8 text or a TLang .lng file.'));
  end;

  function ReadCardinal: Cardinal;
  begin
    if Length(Data) - Offset < SizeOf(Result) then
      InvalidFile;
    Move(Data[Offset], Result, SizeOf(Result));
    Inc(Offset, SizeOf(Result));
  end;

  function ReadString: string;
  begin
    var Count := ReadCardinal;
    if Count > Cardinal((Length(Data) - Offset) div SizeOf(Char)) then
      InvalidFile;
    SetLength(Result, Count);
    if Count > 0 then
      Move(Data[Offset], Result[1], Count * SizeOf(Char));
    Inc(Offset, Count * SizeOf(Char));
  end;

begin
  Result := nil;
  if FileName.Trim = '' then
    Exit;
  var Stream := Storage.OpenRead(FileName);
  try
    if (Stream.Size <= 0) or (Stream.Size > MaxTranslationSize) then
      InvalidFile;
    SetLength(Data, Stream.Size);
    Stream.ReadBuffer(Data[0], Length(Data));
  finally
    Stream.Free;
  end;
  var Lines := TStringList.Create;
  try
    try
      var Binary := SameText(ExtractFileExt(FileName), '.lng') or
        ((Length(Data) >= 8) and (Data[2] = 0) and (Data[3] = 0));
      if Binary then
      begin
        Offset := 0;
        ReadString; // Original keys precede the language dictionaries.
        var Count := ReadCardinal;
        if Count > Cardinal((Length(Data) - Offset) div 8) then
          InvalidFile;
        var Found := False;
        for var i := 1 to Count do
        begin
          var Code := ReadString;
          var Values := ReadString;
          if (Count = 1) or SameText(Code, NormalizeLanguage(Language)) then
          begin
            if Found then
              InvalidFile;
            Lines.Text := Values;
            Found := True;
          end;
        end;
        if Offset <> Length(Data) then
          InvalidFile;
        if not Found then
          raise EConvertError.Create(Translate('The translation file does not contain the selected language.'));
      end
      else
      begin
        Offset := 0;
        if (Length(Data) >= 3) and (Data[0] = $EF) and (Data[1] = $BB) and (Data[2] = $BF) then
          Offset := 3;
        var Text: string;
        try
          Text := TEncoding.UTF8.GetString(Data, Offset, Length(Data) - Offset);
        except
          on E: EEncodingError do
            InvalidFile;
        end;
        var Encoded := TEncoding.UTF8.GetBytes(Text);
        if (Length(Encoded) <> Length(Data) - Offset) or
          ((Length(Encoded) > 0) and not CompareMem(@Encoded[0], @Data[Offset], Length(Encoded))) then
          InvalidFile;
        Lines.Text := Text;
      end;
      Result := TStringList.Create;
      Result.CaseSensitive := True;
      for var Line in Lines do
      begin
        var Key := OriginalTranslationKey(Line);
        if Key = '' then
          Continue;
        // Leading/trailing spaces can be part of an original key or translation.
        var Value := Line.Substring(Key.Length + 1);
        if Value <> '' then
        begin
          for var Existing in Result do
            if OriginalTranslationKey(Existing) = Key then
              InvalidFile;
          Result.Add(Key + '=' + Value);
        end;
      end;
      if Result.Count = 0 then
        raise EConvertError.Create(Translate('The translation file contains no translations for this application.'));
    except
      FreeAndNil(Result);
      raise;
    end;
  finally
    Lines.Free;
  end;
end;

procedure TFormStyles.SaveTranslationTemplate(const Storage: IStorage; const FileName: string);
begin
  var Lines := TStringList.Create;
  var Content := TMemoryStream.Create;
  try
    Lines.WriteBOM := True;
    Lines.Add('# RetroMul translation template — UTF-8');
    Lines.Add('# Original English key=Your translation');
    Lines.Add('# Preserve spaces, format placeholders (%d, %s, %.1f, %%) and file filter patterns.');
    Lines.Add('# Empty values use the selected built-in language.');
    Lines.Add('');
    for var Key in Lang.Original do
      Lines.Add(Key + '=');
    Lines.SaveToStream(Content, TEncoding.UTF8);
    if FileName.StartsWith('content://') then
    begin
      var Output := Storage.OpenWrite(FileName);
      try
        Content.Position := 0;
        Output.CopyFrom(Content, Content.Size);
      finally
        Output.Free;
      end;
    end
    else
      Storage.WriteAtomic(FileName, Content);
  finally
    Content.Free;
    Lines.Free;
  end;
end;

procedure TFormStyles.Loaded;

  procedure AddTranslation(const Key, Russian, Portuguese: string);
  begin
    Lang.Original.Add(Key);
    Lang.LangStr['ru'].Values[Key] := Russian;
    Lang.LangStr['pt'].Values[Key] := Portuguese;
  end;

begin
  inherited;

  AddTranslation('End emulation', 'Завершить', 'Encerrar emulação');
  AddTranslation('GameCube video standard', 'Видеостандарт GameCube', 'Padrão de vídeo do GameCube');
  AddTranslation('Choose the default video standard used at startup. Reopen the image to apply.', 'Выберите исходный видеостандарт. Чтобы применить настройку, откройте образ заново.', 'Escolha o padrão de vídeo inicial. Reabra a imagem para aplicar.');
  AddTranslation('GameCube graphics acceleration (Vulkan)', 'Ускорение графики GameCube (Vulkan)', 'Aceleração gráfica do GameCube (Vulkan)');
  AddTranslation('Use Vulkan to decode large CMPR, I4, I8, IA8, RGB565 and RGB5A3 textures and accelerate supported GX draws. Reopen the image to apply.', 'Vulkan ускоряет декодирование крупных текстур CMPR, I4, I8, IA8, RGB565 и RGB5A3, а также поддерживаемую отрисовку GX. Чтобы применить настройку, откройте образ заново.', 'Usa o Vulkan para decodificar texturas grandes CMPR, I4, I8, IA8, RGB565 e RGB5A3, além de acelerar operações de desenho GX compatíveis. Reabra a imagem para aplicar.');
  AddTranslation('GameCube CPU recompiler (experimental)', 'Рекомпилятор ЦП GameCube (экспериментальный)', 'Recompilador de CPU do GameCube (experimental)');
  AddTranslation('Compile frequently executed GameCube CPU instructions. Performance varies by game. Reopen the image to apply.', 'Компилирует часто выполняемые инструкции ЦП GameCube. Производительность зависит от игры. Чтобы применить настройку, откройте образ заново.', 'Compila as instruções mais executadas da CPU do GameCube. O desempenho varia de acordo com o jogo. Reabra a imagem para aplicar.');
  AddTranslation('Memory card A', 'Карта памяти A', 'Cartão de memória A');
  AddTranslation('Memory card B', 'Карта памяти B', 'Cartão de memória B');
  AddTranslation('Steering left', 'Руль влево', 'Virar à esquerda');
  AddTranslation('Steering right', 'Руль вправо', 'Virar à direita');
  AddTranslation('Logitech Speed Force steering wheel', 'Руль Logitech Speed Force', 'Volante Logitech Speed Force');
  AddTranslation('DK Bongos', 'Барабаны DK Bongos', 'Tambores DK Bongos');
  AddTranslation('GameCube dance mat', 'Танцевальный коврик GameCube', 'Tapete de dança do GameCube');
  AddTranslation('GameCube ASCII keyboard', 'Клавиатура GameCube ASCII', 'Teclado ASCII do GameCube');
  AddTranslation('Nintendo WaveBird', 'Беспроводной геймпад Nintendo WaveBird', 'Controle sem fio Nintendo WaveBird');
  AddTranslation('WaveBird receiver only', 'Только приёмник WaveBird', 'Somente receptor WaveBird');
  AddTranslation('Use the physical or on-screen keyboard. Press Ctrl+F1 for controls help.',
    'Используйте обычную или экранную клавиатуру. Ctrl+F1 открывает справку по управлению.',
    'Use o teclado físico ou na tela. Pressione Ctrl+F1 para ver a ajuda dos controles.');
  AddTranslation('Left bongo (upper, Y)', 'Левый барабан (верх, Y)', 'Tambor esquerdo (superior, Y)');
  AddTranslation('Left bongo (lower, B)', 'Левый барабан (низ, B)', 'Tambor esquerdo (inferior, B)');
  AddTranslation('Right bongo (upper, X)', 'Правый барабан (верх, X)', 'Tambor direito (superior, X)');
  AddTranslation('Right bongo (lower, A)', 'Правый барабан (низ, A)', 'Tambor direito (inferior, A)');
  AddTranslation('Clap (R)', 'Хлопок (R)', 'Palma (R)');
  AddTranslation('Accelerator (left stick)', 'Газ (левый стик)', 'Acelerador (analógico esquerdo)');
  AddTranslation('Brake (left stick)', 'Тормоз (левый стик)', 'Freio (analógico esquerdo)');
  AddTranslation('Brake (right stick)', 'Тормоз (правый стик)', 'Freio (analógico direito)');
  AddTranslation('Accelerator (right stick)', 'Газ (правый стик)', 'Acelerador (analógico direito)');
  AddTranslation('GameCube microphone', 'Микрофон GameCube', 'Microfone do GameCube');
  AddTranslation('GameCube microphone button', 'Кнопка микрофона GameCube', 'Botão do microfone do GameCube');
  AddTranslation('Use a memory card slot for voice input. Reopen the image to apply.',
    'Использовать слот карты памяти для микрофона. Чтобы применить настройку, откройте образ заново.',
    'Use um slot de cartão de memória para entrada de voz. Reabra a imagem para aplicar.');
  AddTranslation('GameCube controller rumble', 'Вибрация геймпадов GameCube', 'Vibração dos controles de GameCube');
  AddTranslation('Vibrate the gamepad assigned to each GameCube port when requested by the game.', 'Включать вибрацию геймпада, назначенного порту GameCube, по команде игры.', 'Vibra o controle associado a cada porta do GameCube quando o jogo solicitar.');
  AddTranslation('Connect a virtual memory card. Reopen the image to apply.', 'Подключить виртуальную карту памяти. Чтобы применить настройку, откройте образ заново.', 'Conecte um cartão de memória virtual. Reabra a imagem para aplicar.');
  AddTranslation('Invalid GameCube memory card size.', 'Недопустимый размер карты памяти GameCube.', 'Tamanho inválido do cartão de memória de GameCube.');
  AddTranslation('Experimental GameCube emulation. Game compatibility is limited.', 'Экспериментальная эмуляция GameCube. Совместимость с играми ограничена.', 'Emulação experimental de GameCube. A compatibilidade com jogos é limitada.');
  AddTranslation('GameCube emulation stopped. Details: %s', 'Эмуляция GameCube остановлена. Подробности: %s', 'A emulação do GameCube parou. Detalhes: %s');
  AddTranslation('Open a GameCube ISO, GCM or GCZ file directly.', 'Откройте файл GameCube в формате ISO, GCM или GCZ напрямую.', 'Abra diretamente um arquivo ISO, GCM ou GCZ do GameCube.');
  AddTranslation('Invalid GameCube GCZ image.', 'Недопустимый образ GameCube в формате GCZ.', 'Imagem GCZ do GameCube inválida.');
  AddTranslation('GameCube snapshot has no booted game.', 'В снимке GameCube нет запущенной игры.', 'O estado do GameCube não contém um jogo iniciado.');
  AddTranslation('Invalid GameCube video snapshot state.', 'Неверное состояние видеовыхода в снимке GameCube.', 'Estado de vídeo inválido no salvamento do GameCube.');
  AddTranslation('Invalid GameCube drive snapshot state.', 'Неверное состояние дисковода в снимке GameCube.', 'Estado da unidade de disco inválido no salvamento do GameCube.');
  AddTranslation('Invalid GameCube GX snapshot state.', 'Неверное состояние графического процессора в снимке GameCube.', 'Estado do processador gráfico inválido no salvamento do GameCube.');
  AddTranslation('Invalid GameCube DSP snapshot state.', 'Неверное состояние звукового процессора в снимке GameCube.', 'Estado do processador de áudio inválido no salvamento do GameCube.');
  AddTranslation('Invalid GameCube JAudio snapshot state.', 'Неверное состояние JAudio в снимке GameCube.', 'Estado do JAudio inválido no salvamento do GameCube.');
  AddTranslation('Invalid GameCube disc header', 'Неверный заголовок диска GameCube', 'Cabeçalho do disco de GameCube inválido');
  AddTranslation('Invalid GameCube disc layout', 'Неверная структура диска GameCube', 'Estrutura do disco de GameCube inválida');
  AddTranslation('GameCube disc read exceeds image bounds', 'Чтение диска GameCube выходит за пределы образа', 'A leitura do disco de GameCube ultrapassa o tamanho da imagem');
  AddTranslation('Invalid GameCube apploader', 'Неверный загрузчик GameCube', 'Carregador do GameCube inválido');
  AddTranslation('Invalid GameCube apploader function address', 'Неверный адрес функции загрузчика GameCube', 'Endereço de função do carregador do GameCube inválido');
  AddTranslation('GameCube apploader did not return', 'Загрузчик GameCube не завершил вызов', 'O carregador do GameCube não concluiu a chamada');
  AddTranslation('Too many GameCube apploader transfers', 'Превышено число запросов чтения от загрузчика GameCube', 'O carregador do GameCube excedeu o limite de leituras');
  AddTranslation('Invalid GameCube executable entry point', 'Неверная точка входа исполняемого файла GameCube', 'Ponto de entrada do executável de GameCube inválido');
  AddTranslation('C Stick ↑', 'Стик C ↑', 'Analógico C ↑');
  AddTranslation('C Stick ↓', 'Стик C ↓', 'Analógico C ↓');
  AddTranslation('C Stick ←', 'Стик C ←', 'Analógico C ←');
  AddTranslation('C Stick →', 'Стик C →', 'Analógico C →');
  AddTranslation('Platform grouping', 'Группировка платформ', 'Agrupamento de plataformas');
  AddTranslation('Group platforms in the library sidebar.', 'Группировать платформы в левом меню библиотеки.', 'Agrupar plataformas na barra lateral da biblioteca.');
  AddTranslation('By manufacturer', 'По производителю', 'Por fabricante');
  AddTranslation('By type', 'По типу', 'Por tipo');
  AddTranslation('Home console', 'Домашняя консоль', 'Console de mesa');
  AddTranslation('Home consoles', 'Домашние консоли', 'Consoles de mesa');
  AddTranslation('Handheld console', 'Портативная консоль', 'Console portátil');
  AddTranslation('Handheld consoles', 'Портативные консоли', 'Consoles portáteis');
  AddTranslation('Computer', 'Компьютер', 'Computador');
  AddTranslation('Computers', 'Компьютеры', 'Computadores');
  AddTranslation('Arcade system', 'Аркадная система', 'Sistema de arcade');
  AddTranslation('Arcade systems', 'Аркадные системы', 'Sistemas de arcade');
  AddTranslation('Software platform', 'Программная платформа', 'Plataforma de software');
  AddTranslation('Software platforms', 'Программные платформы', 'Plataformas de software');
  Lang.Original.Add('Pause on startup');
  Lang.Original.Add(PauseOnStartupDescription);
  Lang.Original.Add('Hard reset');
  Lang.Original.Add('Emulation mode');
  Lang.Original.Add(NesEmulationModeDescription);
  Lang.Original.Add(SnesEmulationModeDescription);
  Lang.Original.Add(GBEmulationModeDescription);
  Lang.Original.Add(GBAEmulationModeDescription);
  Lang.Original.Add('Cycle-accurate');
  Lang.Original.Add('Fast');
  Lang.Original.Add('Show hidden games');
  Lang.Original.Add('Include games marked as hidden in gamelist.xml.');
  Lang.Original.Add('Hidden games');
  Lang.Original.Add('No hidden games');
  Lang.Original.Add('Manage hidden games');
  if Lang.Original.IndexOf('Edit') < 0 then
    Lang.Original.Add('Edit');
  Lang.Original.Add('No matching hidden games');
  Lang.Original.Add('Unhide');
  Lang.Original.Add('Game is now visible in the library.');
  Lang.Original.Add('Unable to unhide the game: ');
  Lang.Original.Add('Unable to hide the game: ');
  Lang.Original.Add('Hide game');
  Lang.Original.Add('ROM file not found.');
  Lang.LangStr['ru'].Values['Pause on startup'] := 'Ставить на паузу при запуске';
  Lang.LangStr['ru'].Values[PauseOnStartupDescription] :=
    'При запуске из сохранения игра встанет на паузу и откроется меню. Новая игра запускается сразу.';
  Lang.LangStr['ru'].Values['Hard reset'] := 'Жесткий сброс';
  Lang.LangStr['ru'].Values['Emulation mode'] := 'Режим эмуляции';
  Lang.LangStr['ru'].Values[SnesEmulationModeDescription] :=
    'Быстрый режим обрабатывает такты, спрайты и изображение Mode 7 пакетами, сохраняя аппаратные тайминги.';
  Lang.LangStr['ru'].Values[NesEmulationModeDescription] :=
    'Быстрый режим обрабатывает инструкции процессора и строки изображения пакетами, если это позволяет картридж, ' +
    'и использует упрощённую фильтрацию звука.';
  Lang.LangStr['ru'].Values[GBEmulationModeDescription] :=
    'Быстрый режим обрабатывает несколько тактов за раз там, где это позволяет сохранить тайминги.';
  Lang.LangStr['ru'].Values[GBAEmulationModeDescription] :=
    'Быстрый режим ускоряет обработку инструкций и фоновых слоёв, сохраняя аппаратные тайминги.';
  Lang.LangStr['ru'].Values['Cycle-accurate'] := 'Потактовый';
  Lang.LangStr['ru'].Values['Fast'] := 'Быстрый';
  Lang.LangStr['ru'].Values['Show hidden games'] := 'Отображать скрытые игры';
  Lang.LangStr['ru'].Values['Include games marked as hidden in gamelist.xml.'] :=
    'Показывать игры, отмеченные как скрытые в gamelist.xml.';
  Lang.LangStr['ru'].Values['Hidden games'] := 'Скрытые игры';
  Lang.LangStr['ru'].Values['No hidden games'] := 'Нет скрытых игр';
  Lang.LangStr['ru'].Values['Manage hidden games'] := 'Управление скрытыми играми';
  Lang.LangStr['ru'].Values['No matching hidden games'] := 'Скрытые игры не найдены';
  Lang.LangStr['ru'].Values['Edit'] := 'Редактировать';
  Lang.LangStr['ru'].Values['Unhide'] := 'Убрать из скрытых';
  Lang.LangStr['ru'].Values['Game is now visible in the library.'] := 'Игра снова отображается в библиотеке.';
  Lang.LangStr['ru'].Values['Unable to unhide the game: '] := 'Не удалось убрать игру из скрытых: ';
  Lang.LangStr['ru'].Values['Unable to hide the game: '] := 'Не удалось скрыть игру: ';
  Lang.LangStr['ru'].Values['Hide game'] := 'Скрыть';
  Lang.LangStr['ru'].Values['ROM file not found.'] := 'Файл ROM не найден.';
  Lang.LangStr['pt'].Values['Pause on startup'] := 'Pausar ao iniciar';
  Lang.LangStr['pt'].Values[PauseOnStartupDescription] :=
    'Ao iniciar a partir de um estado salvo, o jogo fica em pausa e o menu é aberto. Um jogo novo começa imediatamente.';
  Lang.LangStr['pt'].Values['Hard reset'] := 'Reinicialização completa';
  Lang.LangStr['pt'].Values['Show hidden games'] := 'Mostrar jogos ocultos';
  Lang.LangStr['pt'].Values['Include games marked as hidden in gamelist.xml.'] :=
    'Mostrar jogos marcados como ocultos em gamelist.xml.';
  Lang.LangStr['pt'].Values['Hidden games'] := 'Jogos ocultos';
  Lang.LangStr['pt'].Values['No hidden games'] := 'Nenhum jogo oculto';
  Lang.LangStr['pt'].Values['Manage hidden games'] := 'Gerenciar jogos ocultos';
  Lang.LangStr['pt'].Values['No matching hidden games'] := 'Nenhum jogo oculto encontrado';
  Lang.LangStr['pt'].Values['Edit'] := 'Editar';
  Lang.LangStr['pt'].Values['Unhide'] := 'Mostrar jogo';
  Lang.LangStr['pt'].Values['Game is now visible in the library.'] := 'O jogo está visível na biblioteca.';
  Lang.LangStr['pt'].Values['Unable to unhide the game: '] := 'Não foi possível mostrar o jogo: ';
  Lang.LangStr['pt'].Values['Unable to hide the game: '] := 'Não foi possível ocultar o jogo: ';
  Lang.LangStr['pt'].Values['Hide game'] := 'Ocultar';
  Lang.LangStr['pt'].Values['ROM file not found.'] := 'Arquivo ROM não encontrado.';
  Lang.LangStr['pt'].Values[GBAEmulationModeDescription] :=
    'O modo rápido reduz o trabalho de processamento de instruções e camadas de fundo, preservando a temporização do hardware.';
  Lang.LangStr['pt'].Values[SnesEmulationModeDescription] :=
    'O modo rápido agrupa ciclos, a avaliação de sprites e a renderização do Modo 7, preservando a temporização do hardware.';
  Lang.LangStr['pt'].Values[GBEmulationModeDescription] :=
    'O modo rápido processa vários ciclos de hardware juntos quando a temporização permite.';
end;

procedure TFormStyles.SetLanguage(const Language: string; const Translation: TStrings);
begin
  var Code := NormalizeLanguage(Language);
  FSelectedLanguage := Code;
  if Translation <> nil then
  begin
    var Values := TStringList.Create;
    try
      Values.CaseSensitive := True;
      Values.Assign(Lang.LangStr[Code]);
      for var Line in Translation do
      begin
        var Key := OriginalTranslationKey(Line);
        if Key = '' then
          Continue;
        var Found := False;
        for var i := 0 to Values.Count - 1 do
          if OriginalTranslationKey(Values[i]) = Key then
          begin
            Values[i] := Line;
            Found := True;
            Break;
          end;
        if not Found then
          Values.Add(Line);
      end;
      if Lang.Lang.StartsWith('custom-') and (Lang.LangStr[Lang.Lang].Text = Values.Text) then
        Exit;
      // Keep the previous dictionary for reverse lookup during UI relocalization.
      FCustomIndex := 1 - FCustomIndex;
      Code := 'custom-' + IntToStr(FCustomIndex);
      Lang.AddLang(Code);
      Lang.LangStr[Code].Assign(Values);
    finally
      Values.Free;
    end;
  end;
  if Lang.Lang <> Code then
    Lang.Lang := Code;
end;

procedure TFormStyles.RelocalizeUI(Root: TFmxObject; const PreviousLanguage: string);

  function Localized(const Value: string): string;
  begin
    Result := Value;
    if Value = '' then
      Exit;
    if Lang.Original.IndexOf(Value) >= 0 then
      Exit(Translate(Value));
    var Old := Lang.LangStr[PreviousLanguage];
    if Old <> nil then
      for var i := 0 to Old.Count - 1 do
        if Old.ValueFromIndex[i] = Value then
          Exit(Translate(Old.Names[i]));
  end;

  procedure Visit(Obj: TFmxObject);
  begin
    if Obj is TPlatformGamepad then
      TPlatformGamepad(Obj).ApplyLanguage;
    if Obj is TScreenKeyboard then
      TScreenKeyboard(Obj).Repaint;
    // Editable text is user data. Translate prompts and UI captions only.
    for var Name in ['Text', 'TextPrompt', 'Hint'] do
    begin
      if (Name = 'Text') and (Obj is TCustomEdit) then
        Continue;

      var Prop := GetPropInfo(Obj.ClassInfo, Name);
      if (Prop <> nil) and (Prop.PropType^.Kind in [tkString, tkLString, tkWString, tkUString]) then
      begin
        var Value := GetStrProp(Obj, Prop);
        var NewValue := Localized(Value);
        if NewValue <> Value then
          SetStrProp(Obj, Prop, NewValue);
      end;
    end;
    if Obj is TComboBox then
    begin
      var Combo := TComboBox(Obj);
      var Selected := Combo.ItemIndex;
      for var i := 0 to Combo.Items.Count - 1 do
        Combo.Items[i] := Localized(Combo.Items[i]);
      Combo.ItemIndex := Selected;
    end;
    if Obj is TCustomEdit then
      Exit;

    if Obj.Children <> nil then
      for var Child in Obj.Children do
        Visit(Child);
  end;

begin
  if (Root <> nil) and (PreviousLanguage <> Lang.Lang) then
    Visit(Root);
end;

end.

