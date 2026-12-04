const
  tekkenFiles: array[0..11] of TPSArcadeROMFile = (
    (Name: 'te2verc.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $100000;
     CRC: $A24C8C57; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te2verc.2j'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $100000;
     CRC: $3224C298; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1verb.2k'; Region: TPSArcadeRegion.ProgramROM; Offset: $0200000; Size: $100000;
     CRC: $B9860B29; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1verb.2f'; Region: TPSArcadeRegion.ProgramROM; Offset: $0200001; Size: $100000;
     CRC: $3DC01AAD; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1rom0l.ic5'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $200000;
     CRC: $03786E09; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1rom0u.ic6'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $200000;
     CRC: $75D91051; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1rom1l.ic3'; Region: TPSArcadeRegion.DataROM; Offset: $0400000; Size: $200000;
     CRC: $81416F8E; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1rom1u.ic8'; Region: TPSArcadeRegion.DataROM; Offset: $0400001; Size: $200000;
     CRC: $FA7BA433; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1rom2l.ic4'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $200000;
     CRC: $41D77846; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1rom2u.ic7'; Region: TPSArcadeRegion.DataROM; Offset: $0800001; Size: $200000;
     CRC: $A678987E; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'te1sprog.6d'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $040000;
     CRC: $849587E9; Wiring: TPSArcadeWiring.Linear),
    (Name: 'te1wave.8k'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $200000;
     CRC: $FCE6C57A; Wiring: TPSArcadeWiring.Linear)
  );
  tekken3Files: array[0..12] of TPSArcadeROMFile = (
    (Name: 'tet2vere1.2e'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $7DED5461; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet2vere1.2j'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $25C96E1E; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1rom0l.6'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $400000;
     CRC: $2886BB32; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1rom0u.9'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $400000;
     CRC: $C5705B92; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1rom1l.7'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $400000;
     CRC: $0397D283; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1rom1u.10'; Region: TPSArcadeRegion.DataROM; Offset: $0800001; Size: $400000;
     CRC: $502BA5CD; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1rom2l.8'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $400000;
     CRC: $E03B1C24; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1rom2u.11'; Region: TPSArcadeRegion.DataROM; Offset: $1000001; Size: $400000;
     CRC: $75EB2AB3; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1fl3l.12'; Region: TPSArcadeRegion.DataROM; Offset: $1800000; Size: $200000;
     CRC: $45513073; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1fl3u.13'; Region: TPSArcadeRegion.DataROM; Offset: $1800001; Size: $200000;
     CRC: $1917D993; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'tet1vere.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $C92B98D1; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'tet1wave0.5'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $400000;
     CRC: $77BA7975; Wiring: TPSArcadeWiring.Linear),
    (Name: 'tet1wave1.4'; Region: TPSArcadeRegion.Samples; Offset: $0400000; Size: $400000;
     CRC: $FFEBA79F; Wiring: TPSArcadeWiring.Linear)
  );
  sfexFiles: array[0..12] of TPSArcadeROMFile = (
    (Name: 'm534002c-13.ic353'; Region: TPSArcadeRegion.ProgramROM; Offset: $000000; Size: $080000;
     CRC: $50033AF6; Wiring: TPSArcadeWiring.Linear),
    (Name: 'cp01.ic652'; Region: TPSArcadeRegion.MainKey; Offset: $000000; Size: $000008;
     CRC: $BB7BA033; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfee_04a.2h'; Region: TPSArcadeRegion.CountryROM; Offset: $0000000; Size: $080000;
     CRC: $092CFA2E; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-05m.3h'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $400000;
     CRC: $EAB781FE; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-06m.4h'; Region: TPSArcadeRegion.DataROM; Offset: $0400000; Size: $400000;
     CRC: $999DE60C; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-07m.5h'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $400000;
     CRC: $76117B0A; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-08m.2k'; Region: TPSArcadeRegion.DataROM; Offset: $0C00000; Size: $400000;
     CRC: $A36BBEC5; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-09m.3k'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $400000;
     CRC: $62C424CC; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-10m.4k'; Region: TPSArcadeRegion.DataROM; Offset: $1400000; Size: $400000;
     CRC: $83791A8B; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe_02.2e'; Region: TPSArcadeRegion.SoundProgram; Offset: $000000; Size: $020000;
     CRC: $1908475C; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe_03.3e'; Region: TPSArcadeRegion.SoundProgram; Offset: $020000; Size: $020000;
     CRC: $95C1E2E0; Wiring: TPSArcadeWiring.Linear),
    (Name: 'sfe-01m.3b'; Region: TPSArcadeRegion.Samples; Offset: $000000; Size: $400000;
     CRC: $F5AFFF0D; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'cp04'; Region: TPSArcadeRegion.GameKey; Offset: $000000; Size: $000008;
     CRC: $E0DC24AE; Wiring: TPSArcadeWiring.Linear)
  );
  sfex2Files: array[0..10] of TPSArcadeROMFile = (
    (Name: 'm534002c-59.ic353'; Region: TPSArcadeRegion.ProgramROM; Offset: $000000; Size: $080000;
     CRC: $E860EA8B; Wiring: TPSArcadeWiring.Linear),
    (Name: 'cp10.ic652'; Region: TPSArcadeRegion.MainKey; Offset: $000000; Size: $000008;
     CRC: $7808FCEF; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2e_04.2h'; Region: TPSArcadeRegion.CountryROM; Offset: $0000000; Size: $080000;
     CRC: $77E1622B; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2-05m.3h'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $78726B17; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2-06m.4h'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $800000;
     CRC: $BE1075ED; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2-07m.5h'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $800000;
     CRC: $6496C6ED; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2-08m.2k'; Region: TPSArcadeRegion.DataROM; Offset: $1800000; Size: $800000;
     CRC: $3194132E; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2-09m.3k'; Region: TPSArcadeRegion.DataROM; Offset: $2000000; Size: $400000;
     CRC: $075AE585; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2_02.2e'; Region: TPSArcadeRegion.SoundProgram; Offset: $000000; Size: $020000;
     CRC: $9489875E; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ex2-01m.3a'; Region: TPSArcadeRegion.Samples; Offset: $000000; Size: $400000;
     CRC: $14A5BB0E; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'cp08'; Region: TPSArcadeRegion.GameKey; Offset: $000000; Size: $000008;
     CRC: $A63D6FA6; Wiring: TPSArcadeWiring.Linear)
  );
  myangel3Files: array[0..7] of TPSArcadeROMFile = (
    (Name: 'kqt1vera.1j'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $DF7AEF8A; Wiring: TPSArcadeWiring.Linear),
    (Name: 'kqt1vera.1l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0200000; Size: $200000;
     CRC: $FFC51C01; Wiring: TPSArcadeWiring.Linear),
    (Name: 'kqt1prg0l.ic2'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $D67EEE66; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kqt1prg0u.ic5'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $800000;
     CRC: $4D1C7BF3; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kqt1prg1l.ic3'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $800000;
     CRC: $298D8EEB; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kqt1prg1u.ic6'; Region: TPSArcadeRegion.DataROM; Offset: $1000001; Size: $800000;
     CRC: $911783DB; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kqt1sprog.7e'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $040000;
     CRC: $BB1888A6; Wiring: TPSArcadeWiring.Linear),
    (Name: 'kqt1wave.8k'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $400000;
     CRC: $92CA8E4F; Wiring: TPSArcadeWiring.Linear; MirrorOffset: $800000)
  );
  pocketrcFiles: array[0..5] of TPSArcadeROMFile = (
    (Name: 'pkr1verb.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $100000;
     CRC: $300D906A; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pkr1verb.2j'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $100000;
     CRC: $D5F47526; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pkr1rom0l.ic5'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $200000;
     CRC: $6C9B074C; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pkr1rom0u.ic6'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $200000;
     CRC: $A55C0906; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pkr1verb.6d'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $040000;
     CRC: $9BF08992; Wiring: TPSArcadeWiring.Linear),
    (Name: 'pkr1wave.8k'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $400000;
     CRC: $72517C46; Wiring: TPSArcadeWiring.Linear; MirrorOffset: $800000)
  );
  primglexFiles: array[0..7] of TPSArcadeROMFile = (
    (Name: 'pg1vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $100000;
     CRC: $FC15FD1A; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pg1vera.2j'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $100000;
     CRC: $79955553; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pg1rom0u.ic5'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $200000;
     CRC: $2A503F2F; Wiring: TPSArcadeWiring.Interleave; FileSize: $400000),
    (Name: 'pg1rom0l.ic6'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $200000;
     CRC: $54CEF992; Wiring: TPSArcadeWiring.Interleave; FileSize: $400000),
    (Name: 'pg1rom1u.ic3'; Region: TPSArcadeRegion.DataROM; Offset: $0400000; Size: $200000;
     CRC: $1EE41152; Wiring: TPSArcadeWiring.Interleave; FileSize: $400000),
    (Name: 'pg1rom1l.ic8'; Region: TPSArcadeRegion.DataROM; Offset: $0400001; Size: $200000;
     CRC: $59B5A71C; Wiring: TPSArcadeWiring.Interleave; FileSize: $400000),
    (Name: 'pg1sprog.6d'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $040000;
     CRC: $E7C3396D; Wiring: TPSArcadeWiring.Linear),
    (Name: 'pg1wave.8k'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $400000;
     CRC: $FC9AD9EB; Wiring: TPSArcadeWiring.SwapBytes; MirrorOffset: $800000)
  );
  kaiunqzFiles: array[0..9] of TPSArcadeROMFile = (
    (Name: 'kw1vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $FD1D2324; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $D8BDEA6B; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1rom0l.12'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $E0768F0B; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1rom0u.11'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $800000;
     CRC: $04101A16; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1rom1l.10'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $800000;
     CRC: $6A4EDFA6; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1rom1u.9'; Region: TPSArcadeRegion.DataROM; Offset: $1000001; Size: $800000;
     CRC: $E6150B0D; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1rom2l.7'; Region: TPSArcadeRegion.DataROM; Offset: $2000000; Size: $800000;
     CRC: $21C376E4; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1rom2u.8'; Region: TPSArcadeRegion.DataROM; Offset: $2000001; Size: $800000;
     CRC: $D850C222; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kw1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $D863FAFA; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'kw1wave0.2'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $800000;
     CRC: $060E52AE; Wiring: TPSArcadeWiring.Linear)
  );
  kartduelFiles: array[0..6] of TPSArcadeROMFile = (
    (Name: 'ktd2vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $7E7D8454; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ktd2vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $6C8AF7E7; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kdt1rom0l.ic12'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $F8A79AEF; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'kdt1rom0u.ic11'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $800000;
     CRC: $BAB0D328; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'at28c16'; Region: TPSArcadeRegion.DefaultEEPROM; Offset: $0000000; Size: $000800;
     CRC: $1BE18A1B; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ktd1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $C2FF1971; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'ktd1wave0.ic2'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $800000;
     CRC: $C54D5539; Wiring: TPSArcadeWiring.Linear)
  );
  lbgrandeFiles: array[0..7] of TPSArcadeROMFile = (
    (Name: 'lg2vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $5ED6B152; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'lg2vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $97C57149; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'lg1rom0l.6'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $400000;
     CRC: $C5DF7F27; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'lg1rom0u.9'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $400000;
     CRC: $74607817; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'lg1fl3l.12'; Region: TPSArcadeRegion.DataROM; Offset: $1800000; Size: $200000;
     CRC: $C9947D3E; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'lg1fl3u.13'; Region: TPSArcadeRegion.DataROM; Offset: $1800001; Size: $200000;
     CRC: $F3D69F45; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'lg1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $DE717A09; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'lg1wave0.5'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $400000;
     CRC: $4647FADA; Wiring: TPSArcadeWiring.Linear)
  );
  mrdrillrFiles: array[0..5] of TPSArcadeROMFile = (
    (Name: 'dri3vera2.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $36B9EEAB; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'dri3vera2.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $811C00D5; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'dri1rom0l.6'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $400000;
     CRC: $021BB2FA; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'dri1rom0u.9'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $400000;
     CRC: $5AAE85EA; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'dri1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $33EA9C0E; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'dri1wave0.5'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $800000;
     CRC: $32928DF1; Wiring: TPSArcadeWiring.Linear)
  );
  pacappFiles: array[0..10] of TPSArcadeROMFile = (
    (Name: 'ppp1vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $6E74BD05; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $B7A2F724; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1rom0l.6'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $400000;
     CRC: $B152FDD8; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1rom0u.9'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $400000;
     CRC: $C615C26E; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1rom1l.7'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $400000;
     CRC: $46EAEDBD; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1rom1u.10'; Region: TPSArcadeRegion.DataROM; Offset: $0800001; Size: $400000;
     CRC: $32F27DCE; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1rom2l.8'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $400000;
     CRC: $DCA7E5ED; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1rom2u.11'; Region: TPSArcadeRegion.DataROM; Offset: $1000001; Size: $400000;
     CRC: $CADA7A0D; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'ppp1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $22242317; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'ppp1wave0.5'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $800000;
     CRC: $184CCC7D; Wiring: TPSArcadeWiring.Linear),
    (Name: 'ppp1wave1.4'; Region: TPSArcadeRegion.Samples; Offset: $0800000; Size: $800000;
     CRC: $CBCF74C5; Wiring: TPSArcadeWiring.Linear)
  );
  pacapp2Files: array[0..7] of TPSArcadeROMFile = (
    (Name: 'pks1vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $AEC428D3; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pks1vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $289E6E8A; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'pks1rom0.ic7'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $91F151FC; Wiring: TPSArcadeWiring.Linear),
    (Name: 'pks1rom1.ic8'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $800000;
     CRC: $8195F981; Wiring: TPSArcadeWiring.Linear),
    (Name: 'pks1rom2.ic9'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $800000;
     CRC: $FEA93DDC; Wiring: TPSArcadeWiring.Linear),
    (Name: 'pks1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $4942B588; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'pks1wave0.ic2'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $800000;
     CRC: $3EBD27C3; Wiring: TPSArcadeWiring.Linear),
    (Name: 'pks1wave1.ic1'; Region: TPSArcadeRegion.Samples; Offset: $0800000; Size: $800000;
     CRC: $07E426B7; Wiring: TPSArcadeWiring.Linear)
  );
  pacappspFiles: array[0..7] of TPSArcadeROMFile = (
    (Name: 'psp1vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $4B6943AF; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'psp1vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $91397F04; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'psp1rom0.ic7'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $7C26FF47; Wiring: TPSArcadeWiring.Linear),
    (Name: 'psp1rom1.ic8'; Region: TPSArcadeRegion.DataROM; Offset: $0800000; Size: $800000;
     CRC: $4B764FC3; Wiring: TPSArcadeWiring.Linear),
    (Name: 'psp1rom2.ic9'; Region: TPSArcadeRegion.DataROM; Offset: $1000000; Size: $800000;
     CRC: $A3FA6730; Wiring: TPSArcadeWiring.Linear),
    (Name: 'psp1vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $47B9CCAB; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'psp1wave0.ic2'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $800000;
     CRC: $44B9A327; Wiring: TPSArcadeWiring.Linear),
    (Name: 'psp1wave1.ic1'; Region: TPSArcadeRegion.Samples; Offset: $0800000; Size: $800000;
     CRC: $C045B09C; Wiring: TPSArcadeWiring.Linear)
  );
  ptblank2Files: array[0..5] of TPSArcadeROMFile = (
    (Name: 'gnb5vera.2l'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000000; Size: $200000;
     CRC: $4D0EF3B7; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'gnb5vera.2p'; Region: TPSArcadeRegion.ProgramROM; Offset: $0000001; Size: $200000;
     CRC: $5D1D19FF; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'gnb1prg0l.ic12'; Region: TPSArcadeRegion.DataROM; Offset: $0000000; Size: $800000;
     CRC: $78746037; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'gnb1prg0u.ic11'; Region: TPSArcadeRegion.DataROM; Offset: $0000001; Size: $800000;
     CRC: $697D3279; Wiring: TPSArcadeWiring.Interleave),
    (Name: 'gnb_vera.11s'; Region: TPSArcadeRegion.SoundProgram; Offset: $0000000; Size: $080000;
     CRC: $D45A53EB; Wiring: TPSArcadeWiring.SwapBytes),
    (Name: 'gnb1waveb.ic2'; Region: TPSArcadeRegion.Samples; Offset: $0000000; Size: $400000;
     CRC: $4E19D9D6; Wiring: TPSArcadeWiring.Linear; MirrorOffset: $800000)
  );
