const
  Catalog: array[0..367] of string = (
    'srmdb||3|0|Sunset Riders (scrambled bootleg of Mega Drive version)|srmdb||0,248,255,0,0|maincpu,4194304|maincpu,u1,3315545021,1,131072,2,0,131072;maincpu,u2,2435170388,0,131072,2,0,131072;ma' +
      'incpu,u3,267259838,262145,131072,2,0,131072;maincpu,u4,4230671681,262144,131072,2,0,131072',
    'mk3mdb||3|0|Mortal Kombat 3 (scrambled bootleg of Mega Drive version)|mk3mdb||0,255,255,0,0|maincpu,4194304|maincpu,1.u1,230693667,524289,131072,2,0,524288;maincpu,1.u1,230693667,1,131072,2,' +
      '131072,524288;maincpu,1.u1,230693667,786433,131072,2,262144,524288;maincpu,1.u1,230693667,262145,131072,2,393216,524288;maincpu,2.u3,1344602677,1572865,262144,2,0,524288;maincpu,2.u3,1344602' +
      '677,1048577,262144,2,262144,524288;maincpu,3.u9,1228145857,2621441,262144,2,0,524288;maincpu,3.u9,1228145857,2097153,262144,2,262144,524288;maincpu,4.u11,2770425528,3670017,262144,2,0,524288' +
      ';maincpu,4.u11,2770425528,3145729,262144,2,262144,524288;maincpu,6.u2,2555575663,524288,131072,2,0,524288;maincpu,6.u2,2555575663,0,131072,2,131072,524288;maincpu,6.u2,2555575663,786432,1310' +
      '72,2,262144,524288;maincpu,6.u2,2555575663,262144,131072,2,393216,524288;maincpu,5.u4,3983174931,1572864,262144,2,0,524288;maincpu,5.u4,3983174931,1048576,262144,2,262144,524288;maincpu,7.u1' +
      '0,2703546577,2621440,262144,2,0,524288;maincpu,7.u10,2703546577,2097152,262144,2,262144,524288;maincpu,8.u12,2172057548,3670016,262144,2,0,524288;maincpu,8.u12,2172057548,3145728,262144,2,26' +
      '2144,524288',
    'biohzdmb||3|0|Bio-Hazard Battle (scrambled bootleg of Mega Drive version)|biohzdmb||0,255,255,0,0|maincpu,4194304|maincpu,u14,3110924940,1,524288,2,0,524288;maincpu,u15,1101589224,0,524288,2' +
      ',0,524288',
    'barek2ch||3|0|Bare Knuckle II (scrambled bootleg of Mega Drive version)|barek2ch||0,255,255,0,0|maincpu,4194304|maincpu,u14,2968393599,1,524288,2,0,524288;maincpu,u15,153502101,0,524288,2,0,' +
      '524288;maincpu,u16,1820413892,1048577,524288,2,0,524288;maincpu,u17,3403780654,1048576,524288,2,0,524288',
    'twinktmb||3|0|Twinkle Tale (bootleg of Mega Drive version)|picword||0,255,255,0,0|maincpu,4194304|maincpu,m2.bin,1145196431,0,524288,2,0,524288;maincpu,m1.bin,1772786030,1,524288,2,0,524288',
    'barek3mba|barek3mb|3|0|Bare Knuckle III (bootleg of Mega Drive version)|picvdp||0,255,255,0,0|maincpu,4194304|maincpu,u4,1796302867,0,524288,2,0,524288;maincpu,u3,2357796442,1,524288,2,0,524' +
      '288;maincpu,u6,2733386210,1048576,524288,2,0,524288;maincpu,u5,4154327080,1048577,524288,2,0,524288;maincpu,u8,1438553410,2097152,524288,2,0,524288;maincpu,u7,3148129669,2097153,524288,2,0,5' +
      '24288',
    'sderby2s||2|0|Super Derby II (satellite board)|derby||0,240,255,0,0|maincpu,65536|maincpu,epr-6450d.ic10,3848898259,0,16384,1,0,16384;maincpu,epr-6504d.ic11,2075354297,16384,16384,1,0,16384',
    'sderbys||2|0|Super Derby (satellite board)|derbyrom||0,240,255,0,0|maincpu,65536|maincpu,v1.2.ic10,3475617145,0,16384,1,0,16384',
    'btlecity||0|0|Vs. Battle City|vsnormal||355,1,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,bc.1d,1789423671,0,8192,1,0,8192;maincpu,bc.1c,3182630875,8192,8192,1,0,8192;maincpu,bc.1b,43' +
      '6242616,16384,8192,1,0,8192;maincpu,bc.1a,2251324553,24576,8192,1,0,8192;gfx1,bc.2b,1666148541,0,8192,1,0,8192;gfx1,bc.2a,2847185413,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,1' +
      '92,1,0,192',
    'starlstr||0|0|Vs. Star Luster|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,sl_04.1d,1339405189,0,8192,1,0,8192;maincpu,sl_03.1c,4067219402,8192,8192,1,0,8192;maincpu,sl' +
      '_02.1b,2466837326,16384,8192,1,0,8192;maincpu,sl_01.1a,3631388388,24576,8192,1,0,8192;gfx1,sl_06.2b,636543015,0,8192,1,0,8192;gfx1,sl_05.2a,733693437,8192,8192,1,0,8192;palette,rp2c0x.pal,12' +
      '22534620,0,192,1,0,192',
    'cstlevna||0|0|Vs. Castlevania|vsvram||258,0,0,0,0|maincpu,131072;palette,192|maincpu,mds-cv.u7,4290704244,0,131072,1,0,131072;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'cluclu||0|0|Vs. Clu Clu Land|vsnormal||355,16,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,cl.6d,513775561,0,8192,1,0,8192;maincpu,cl.6c,3904390055,8192,8192,1,0,8192;maincpu,cl.6b,109' +
      '9885034,16384,8192,1,0,8192;maincpu,cl.6a,1586136151,24576,8192,1,0,8192;gfx1,cl.8b,2517473900,0,8192,1,0,8192;gfx1,cl.8a,3809712017,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,19' +
      '2,1,0,192',
    'drmario||0|0|Vs. Dr. Mario|drmario||257,135,0,0,0|maincpu,65536;gfx1,32768;palette,192|maincpu,dm-uiprg,3587697348,0,65536,1,0,65536;gfx1,dm-u3chr,2441550501,0,32768,1,0,32768;palette,rp2c04' +
      '-0003.pal,4251735947,0,192,1,0,192',
    'excitebk||0|0|Vs. Excitebike (set EB4-3 E)|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-eb4-3e.1d,4119476526,0,8192,1,0,8192;maincpu,mds-eb4-3e.1c,1793069314,8192,8' +
      '192,1,0,8192;maincpu,mds-eb4-3e.1b,4224005221,16384,8192,1,0,8192;maincpu,mds-eb4-3e.1a,3801099086,24576,8192,1,0,8192;gfx1,mds-eb4-3e.2b,2159943504,0,8192,1,0,8192;gfx1,mds-eb4-3e.2a,200244' +
      '3,8192,8192,1,0,8192;palette,rp2c04-0003.pal,4251735947,0,192,1,0,192',
    'excitebko|excitebk|0|0|Vs. Excitebike (set EB4-3 ?)|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-eb4-3.1d,2119491357,0,8192,1,0,8192;maincpu,mds-eb4-3.1c,2310712977' +
      ',8192,8192,1,0,8192;maincpu,mds-eb4-3.1b,1275863192,16384,8192,1,0,8192;maincpu,mds-eb4-3.1a,3115020560,24576,8192,1,0,8192;gfx1,mds-eb4-3.2b,2159943504,0,8192,1,0,8192;gfx1,mds-eb4-3.2a,284' +
      '7185413,8192,8192,1,0,8192;palette,rp2c04-0003.pal,4251735947,0,192,1,0,192',
    'excitebkj|excitebk|0|0|Vs. Excitebike (set EB4-4 A)|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-eb4-4 a.6d,1789423671,0,8192,1,0,8192;maincpu,mds-eb4-4 a.6c,318263' +
      '0875,8192,8192,1,0,8192;maincpu,mds-eb4-4 a.6b,3517965021,16384,8192,1,0,8192;maincpu,mds-eb4-4 a.6a,1181818126,24576,8192,1,0,8192;gfx1,mds-eb4-4 a.8b,1655139410,0,8192,1,0,8192;gfx1,mds-eb' +
      '4-4 a.8a,2847185413,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,192,1,0,192',
    'goonies||0|0|Vs. The Goonies (set E)|vskonami||407,128,0,0,0|maincpu,65536;gfx1,65536;palette,192|maincpu,mds-gn prg e.u7,507743570,0,65536,1,0,65536;gfx1,mds-gn chr e.u4,1280008624,0,65536,' +
      '1,0,65536;palette,rp2c04-0003.pal,4251735947,0,192,1,0,192',
    'iceclimb||0|0|Vs. Ice Climber (set IC4-4 B-1)|vsnormal||8547,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-ic4-4 b.6d,245758411,0,8192,1,0,8192;maincpu,mds-ic4-4 b.6c,1375617934,8' +
      '192,8192,1,0,8192;maincpu,mds-ic4-4 b-1.6b,2830097506,16384,8192,1,0,8192;maincpu,mds-ic4-4 b.6a,2521849165,24576,8192,1,0,8192;gfx1,mds-ic4-4 b.8b,856973492,0,8192,1,0,8192;gfx1,mds-ic4-4 b' +
      '.8a,1321488307,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,192,1,0,192',
    'iceclimba|iceclimb|0|0|Vs. Ice Climber (set IC4-4 ?)|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-ic4-4.1d,1709315941,0,8192,1,0,8192;maincpu,mds-ic4-4.1c,281127227' +
      '3,8192,8192,1,0,8192;maincpu,mds-ic4-4.1b,2142489633,16384,8192,1,0,8192;maincpu,mds-ic4-4.1a,3206114295,24576,8192,1,0,8192;gfx1,mds-ic4-4 b.8b,856973492,0,8192,1,0,8192;gfx1,mds-ic4-4 b.8a' +
      ',1321488307,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,192,1,0,192',
    'nvs_machrider||0|0|Vs. Mach Rider (Endurance Course Version)|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mr-1d,932988089,0,8192,1,0,8192;maincpu,mr-1c,3414575106,8192,' +
      '8192,1,0,8192;maincpu,mr-1b,1430726175,16384,8192,1,0,8192;maincpu,mr-1a,3823341581,24576,8192,1,0,8192;gfx1,mr-2b,866300954,0,8192,1,0,8192;gfx1,mr-2a,1750637016,8192,8192,1,0,8192;palette,' +
      'rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'nvs_machridera|nvs_machrider|0|0|Vs. Mach Rider (Fighting Course Version, set MR4-1 A)|vsnormal||355,0,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-mr4-1 a.1d or 6d,2877162900,0,81' +
      '92,1,0,8192;maincpu,mds-mr4-1 a.1c or 6c,3567468995,8192,8192,1,0,8192;maincpu,mds-mr4-1 a.1b or 6b,3420257998,16384,8192,1,0,8192;maincpu,mds-mr4-1 a.1a or 6a,3853640528,24576,8192,1,0,8192' +
      ';gfx1,mds-mr4-1 a.2b or 8b,1501986358,0,8192,1,0,8192;gfx1,mds-mr4-1 a.2a or 8a,3439254618,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'rbibb||0|0|Vs. Atari R.B.I. Baseball (set 1)|rbibb||462,12,0,0,0|maincpu,65536;gfx1,32768;palette,192|maincpu,rbi-prg,324722556,0,65536,1,0,65536;gfx1,rbi-cha,2747353225,0,32768,1,0,32768;pa' +
      'lette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'rbibba|rbibb|0|0|Vs. Atari R.B.I. Baseball (set 2)|rbibb||462,12,0,0,0|maincpu,65536;gfx1,32768;palette,192|maincpu,rbi-prga,2777914637,0,65536,1,0,65536;gfx1,rbi-cha,2747353225,0,32768,1,0,' +
      '32768;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'suprmriobl|suprmrio|0|0|Vs. Super Mario Bros. (bootleg with Z80, set 1)|vs_smbbl||0,16,0,0,0|maincpu,32768;sound,65536;gfx1,16384;high,256;low,256|maincpu,4.bin,1871016982,0,32768,1,0,32768;' +
      'sound,1.bin,2654296050,0,8192,1,0,8192;gfx1,2.bin,1111592256,0,8192,1,0,8192;gfx1,5.bin,357591942,8192,8192,1,0,8192;high,prom6301.1,2736636720,0,256,1,0,256;low,prom6301.2,27025729,0,256,1,' +
      '0,256',
    'suprmriobl2|suprmrio|0|0|Vs. Super Mario Bros. (bootleg with Z80, set 2)|vs_smbbl||0,16,0,0,0|maincpu,32768;sound,65536;gfx1,16384;high,256;low,256|maincpu,4-27256.bin,1715148627,0,32768,1,0' +
      ',32768;sound,1-2764.bin,2508549639,0,8192,1,0,8192;gfx1,2-2764.bin,1111592256,0,8192,1,0,8192;gfx1,5-2764.bin,357591942,8192,8192,1,0,8192;high,prom6301.1,2736636720,0,256,1,0,256;low,prom63' +
      '01.2,27025729,0,256,1,0,256',
    'bnglngby||0|0|Vs. Raid on Bungeling Bay (RD4-2 B)|vsaux||8547,0,0,0,0|maincpu,32768;gfx1,16384;aux,8192;palette,192|maincpu,mds-rb4-2 b.6d,3511867586,0,8192,1,0,8192;maincpu,mds-rb4-2 b.6c,3' +
      '275241781,8192,8192,1,0,8192;maincpu,mds-rb4-2 b.6b,3802286840,16384,8192,1,0,8192;maincpu,mds-rb4-2 b.6a,38459508,24576,8192,1,0,8192;gfx1,mds-rb4-2 b.8b,3554231979,0,8192,1,0,8192;gfx1,mds' +
      '-rb4-2 b.8a,3389526634,8192,8192,1,0,8192;aux,mds-rb4-2 b.1a,3029940653,0,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'suprmrio||0|0|Vs. Super Mario Bros. (set SM4-4 E)|vsnormal||99,16,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-sm4-4__1dor6d_e.1d or 6d,3192738870,0,8192,1,0,8192;maincpu,mds-sm4-4' +
      '__1cor6c_e.1c or 6c,1581233488,8192,8192,1,0,8192;maincpu,mds-sm4-4__1bor6b_e.1b or 6b,2981656723,16384,8192,1,0,8192;maincpu,mds-sm4-4__1aor6a_e.1a or 6a,448726332,24576,8192,1,0,8192;gfx1,' +
      'mds-sm4-4__2bor8b_e.2b or 8b,1111592256,0,8192,1,0,8192;gfx1,mds-sm4-4__2aor8a_e.2a or 8a,357591942,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,192,1,0,192',
    'suprmrioa|suprmrio|0|0|Vs. Super Mario Bros. (set ?, harder)|vsnormal||99,16,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-sm4-4__1dor6d_e.1d or 6d,3192738870,0,8192,1,0,8192;maincp' +
      'u,__suprmrioa_.1c or 6c,1178714,8192,8192,1,0,8192;maincpu,mds-sm4-4__1bor6b_e.1b or 6b,2981656723,16384,8192,1,0,8192;maincpu,mds-sm4-4__1aor6a_e.1a or 6a,448726332,24576,8192,1,0,8192;gfx1' +
      ',mds-sm4-4__2bor8b_e.2b or 8b,1111592256,0,8192,1,0,8192;gfx1,mds-sm4-4__2aor8a_e.2a or 8a,357591942,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,192,1,0,192',
    'skatekds|suprmrio|0|0|Vs. Skate Kids. (Graphic hack of Super Mario Bros.)|vsnormal||99,16,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-sm4-4__1dor6d_e.1d or 6d,3192738870,0,8192,1,' +
      '0,8192;maincpu,mds-sm4-4__1cor6c_e.1c or 6c,1581233488,8192,8192,1,0,8192;maincpu,mds-sm4-4__1bor6b_e.1b or 6b,2981656723,16384,8192,1,0,8192;maincpu,mds-sm4-4__1aor6a_e.1a or 6a,448726332,2' +
      '4576,8192,1,0,8192;gfx1,__skatekds_.2b,4086825731,0,8192,1,0,8192;gfx1,__skatekds_.2a,2047522795,8192,8192,1,0,8192;palette,rp2c04-0004.pal,204377677,0,192,1,0,192',
    'vsskykid||0|0|Vs. Super SkyKid|vs108||462,5,0,0,0|maincpu,32768;gfx1,32768;palette,192|maincpu,sk-prg1,3476432414,0,32768,1,0,32768;gfx1,sk-cha,2614381997,0,32768,1,0,32768;palette,rp2c04-00' +
      '01.pal,2787721130,0,192,1,0,192',
    'tkoboxng||0|0|Vs. T.K.O. Boxing|tkoboxng||206,0,0,0,0|maincpu,65536;gfx1,65536;palette,192|maincpu,tkoprg.bin,3945642595,0,65536,1,0,65536;gfx1,tkochr.bin,556227493,0,65536,1,0,65536;palette' +
      ',rp2c04-0003.pal,4251735947,0,192,1,0,192',
    'smgolf||0|0|Vs. Stroke & Match Golf (Men Version, set GF4-2 F)|vsnormal||355,33,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-gf4-2 f.1d or 6d,1248997511,0,8192,1,0,8192;maincpu,mds' +
      '-gf4-2 f.1c or 6c,770431587,8192,8192,1,0,8192;maincpu,mds-gf4-2 f.1b or 6b,1736664367,16384,8192,1,0,8192;maincpu,mds-gf4-2 f.1a or 6a,3217125987,24576,8192,1,0,8192;gfx1,mds-gf4-2 f.2b or ' +
      '8b,662873061,0,8192,1,0,8192;gfx1,mds-gf4-2 f.2a or 8a,1855192559,8192,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'smgolfb|smgolf|0|0|Vs. Stroke & Match Golf (Men Version, set GF4-2 ?)|vsnormal||355,33,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-gf4-2.1d,2749531859,0,8192,1,0,8192;maincpu,mds-' +
      'gf4-2.1c,3833062539,8192,8192,1,0,8192;maincpu,mds-gf4-2.1b,2105586961,16384,8192,1,0,8192;maincpu,mds-gf4-2.1a,2071362982,24576,8192,1,0,8192;gfx1,mds-gf4-2 f.2b or 8b,662873061,0,8192,1,0,' +
      '8192;gfx1,mds-gf4-2 f.2a or 8a,1855192559,8192,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'smgolfj|smgolf|0|0|Vs. Stroke & Match Golf (Men Version) (Japan, set GF3 B)|vsnormal||355,33,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-gf3 b.6d,2363717046,0,8192,1,0,8192;maincp' +
      'u,mds-gf3 b.6c,1353267411,8192,8192,1,0,8192;maincpu,mds-gf3 b.6b,2109972255,16384,8192,1,0,8192;maincpu,mds-gf3 b.6a,2609520902,24576,8192,1,0,8192;gfx1,mds-gf3 b.8b,2130083881,0,8192,1,0,8' +
      '192;gfx1,mds-gf3 b.8a,4062730360,8192,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'ladygolfe|smgolf|0|0|Vs. Stroke & Match Golf (Ladies Version, set LG4 E)|vsnormal||355,33,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-lg4 e.1d or 6d,1083089479,0,8192,1,0,8192;mai' +
      'ncpu,mds-lg4 e.1c or 6c,1965116659,8192,8192,1,0,8192;maincpu,mds-lg4 e.1b or 6b,1744044326,16384,8192,1,0,8192;maincpu,mds-lg4 e.1a or 6a,1144600645,24576,8192,1,0,8192;gfx1,mds-lg4 e.2b or' +
      ' 8b,2506197319,0,8192,1,0,8192;gfx1,mds-lg4 e.2a or 8a,3497265073,8192,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'ladygolf|smgolf|0|0|Vs. Stroke & Match Golf (Ladies Version, set LG4 ?)|vsnormal||355,33,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,lg-1d,2334831670,0,8192,1,0,8192;maincpu,lg-1c,318' +
      '1818930,8192,8192,1,0,8192;maincpu,lg-1b,3705504288,16384,8192,1,0,8192;maincpu,lg-1a,648268603,24576,8192,1,0,8192;gfx1,mds-lg4 e.2b or 8b,2506197319,0,8192,1,0,8192;gfx1,mds-lg4 e.2a or 8a' +
      ',3497265073,8192,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'vspinbal||0|0|Vs. Pinball (US, set PN4 E-1)|vsnormal||355,1,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-pn4_1__6d_e.6d,1778145118,0,8192,1,0,8192;maincpu,mds-pn4_1__6c_e.6c,420403' +
      '2722,8192,8192,1,0,8192;maincpu,mds-pn4_1__6b_e.6b,4118645189,16384,8192,1,0,8192;maincpu,mds-pn4_1__6a_e.6a,1678526273,24576,8192,1,0,8192;gfx1,mds-pn4_1__8b_e.8b,2283990686,0,8192,1,0,8192' +
      ';gfx1,mds-pn4_1__8a_e.8a,3421080104,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'vspinbalj|vspinbal|0|0|Vs. Pinball (Japan, set PN3 B)|vsnormal||355,1,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-pn3 b.6d,4249928750,0,8192,1,0,8192;maincpu,mds-pn3 b.6c,15056716' +
      '53,8192,8192,1,0,8192;maincpu,mds-pn3 b.6b,3464447950,16384,8192,1,0,8192;maincpu,mds-pn3 b.6a,1451614958,24576,8192,1,0,8192;gfx1,mds-pn3 b.8b,507505726,0,8192,1,0,8192;gfx1,mds-pn3 b.8a,18' +
      '72116325,8192,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'vsslalom||0|0|Vs. Slalom|vsnormal||355,16,0,0,0|maincpu,32768;gfx1,8192;palette,192|maincpu,mds-sl4.1d,1648402557,0,8192,1,0,8192;maincpu,mds-sl4.1c,667112932,8192,8192,1,0,8192;maincpu,mds-' +
      'sl4.1b,3565313983,16384,8192,1,0,8192;maincpu,mds-sl4.1a,2184396672,24576,8192,1,0,8192;gfx1,mds-sl4.2a,2541465894,0,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'vssoccer||0|0|Vs. Soccer (set SC4-2 A)|vsnormal||355,64,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-sc4-2 a.1d or 6d,1915733436,0,8192,1,0,8192;maincpu,mds-sc4-2 a.1c or 6c,167823' +
      '2328,8192,8192,1,0,8192;maincpu,mds-sc4-2 a.1b or 6b,3512121380,16384,8192,1,0,8192;maincpu,mds-sc4-2 a.1a or 6a,762694194,24576,8192,1,0,8192;gfx1,mds-sc4-2 a.2b or 8b,813373867,0,8192,1,0,' +
      '8192;gfx1,mds-sc4-2 a.2a or 8a,1919115578,8192,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'vssoccera|vssoccer|0|0|Vs. Soccer (set SC4-3 ?)|vsnormal||355,88,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-sc4-3.1d,180691269,0,8192,1,0,8192;maincpu,mds-sc4-3.1c,4046645140,819' +
      '2,8192,1,0,8192;maincpu,mds-sc4-3.1b,649818917,16384,8192,1,0,8192;maincpu,mds-sc4-3.1a,3878773594,24576,8192,1,0,8192;gfx1,mds-sc4-3.2b,813373867,0,8192,1,0,8192;gfx1,mds-sc4-3.2a,191911557' +
      '8,8192,8192,1,0,8192;palette,rp2c04-0003.pal,4251735947,0,192,1,0,192',
    'vsgradus||0|0|Vs. Gradius (US, set GR E)|vskonami||407,128,0,0,0|maincpu,65536;gfx1,65536;palette,192|maincpu,mds-gr__prg_e.u7,3650756743,0,65536,1,0,65536;gfx1,mds-gr__chr_e.u4,600780739,0,' +
      '65536,1,0,65536;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'nvs_platoon||0|0|Vs. Platoon|platoon||323,0,0,0,0|maincpu,131072;gfx1,131072;palette,192|maincpu,prgver0.ic4,3804275390,0,131072,1,0,131072;gfx1,chrver0.ic6,1755182461,0,131072,1,0,131072;pa' +
      'lette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'vstetris||0|0|Vs. Tetris|vsnormal||355,4,0,0,0|maincpu,32768;gfx1,8192;palette,192|maincpu,a000.6c,2460077840,8192,8192,1,0,8192;maincpu,c000.6b,2661079709,16384,8192,1,0,8192;maincpu,e000.6' +
      'a,3219846849,24576,8192,1,0,8192;gfx1,char.8b,1374213123,0,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'nvs_mightybj||0|0|Vs. Mighty Bomb Jack (Japan)|vsnormal||2147,0,0,0,0|maincpu,32768;gfx1,8192;palette,192|maincpu,1d.bin,1440517495,0,8192,1,0,8192;maincpu,1c.bin,354053397,8192,8192,1,0,819' +
      '2;maincpu,1b.bin,2677621948,16384,8192,1,0,8192;maincpu,1a.bin,1995742053,24576,8192,1,0,8192;gfx1,2b.bin,1411753168,0,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'jajamaru||0|0|Vs. Ninja Jajamaru Kun (Japan)|vsnormal||1379,128,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,10.bin,380573444,0,8192,1,0,8192;maincpu,9.bin,3682408468,8192,8192,1,0,819' +
      '2;maincpu,8.bin,3458609777,16384,8192,1,0,8192;maincpu,7.bin,2751910116,24576,8192,1,0,8192;gfx1,12.bin,3374142314,0,8192,1,0,8192;gfx1,11.bin,4026747908,8192,8192,1,0,8192;palette,rp2c0x.pa' +
      'l,1222534620,0,192,1,0,192',
    'topgun||0|0|Vs. Top Gun|vsvram||4354,128,0,0,0|maincpu,131072;palette,192|maincpu,rc-003.u7,2349608437,0,131072,1,0,131072;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'supxevs||0|0|Vs. Super Xevious|supxevs||462,0,0,0,0|maincpu,131072;gfx1,32768;palette,192|maincpu,prg2,1683384816,0,65536,1,0,65536;maincpu,prg1,4285934827,65536,65536,1,0,65536;gfx1,cha,379' +
      '9807028,0,32768,1,0,32768;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'duckhunt||0|0|Vs. Duck Hunt (set DH3 E)|vsgun||611,40,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-dh3 e.1d or 6d,1062334701,0,8192,1,0,8192;maincpu,mds-dh3 e.1c or 6c,2345088876,8' +
      '192,8192,1,0,8192;maincpu,mds-dh3 e.1b or 6b,2688726753,16384,8192,1,0,8192;maincpu,mds-dh3 e.1a or 6a,419881899,24576,8192,1,0,8192;gfx1,mds-dh3 e.2b or 8b,206761000,0,8192,1,0,8192;gfx1,md' +
      's-dh3 e.2a or 8a,1025740275,8192,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'hogalley||0|0|Vs. Hogan''s Alley (set HA4-1 E-1)|vsgun||611,48,0,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-ha4-1 e-1.1d or 6d,545907046,0,8192,1,0,8192;maincpu,mds-ha4-1 e-1.1c or ' +
      '6c,2824418478,8192,8192,1,0,8192;maincpu,mds-ha4-1 e-1.1b or 6b,1905141171,16384,8192,1,0,8192;maincpu,mds-ha4-1 e-1.1a or 6a,4182927442,24576,8192,1,0,8192;gfx1,mds-ha4-1 e-1.2b or 8b,42337' +
      '93965,0,8192,1,0,8192;gfx1,mds-ha4-1 e-1.2a or 8a,2026390198,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'hogalleyi|hogalley|0|0|Vs. Hogan''s Alley (Italian bootleg)|vstwin||611,48,48,0,0|maincpu,32768;gfx1,16384;palette,192|maincpu,mds-ha4_1d_or_6d.6d,491102411,0,8192,1,0,8192;maincpu,mds-ha4_1c_o' +
      'r_6c.6c,3797749868,8192,8192,1,0,8192;maincpu,mds-ha4_1b_or_6b.6b,2273886917,16384,8192,1,0,8192;maincpu,mds-ha4_1a_or_6a.6a,3468574075,24576,8192,1,0,8192;gfx1,mds-ha4_2b_or_8b,4233793965,0' +
      ',8192,1,0,8192;gfx1,mds-ha4_2a_or_8a,2026390198,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'vsgshoe||0|0|Vs. Gumshoe (set GM5)|vsgshoe||3683,0,0,0,0|maincpu,40960;gfx1,16384;palette,192|maincpu,mds-gm5.1d,104543279,0,16384,1,0,16384;maincpu,mds-gm5.1c,3786903902,16384,8192,1,0,8192' +
      ';maincpu,mds-gm5.1b,1534306876,24576,8192,1,0,8192;maincpu,mds-gm5.1a,1894123196,32768,8192,1,0,8192;gfx1,mds-gm5.2b,422327136,0,8192,1,0,8192;gfx1,mds-gm5.2a,2185089400,8192,8192,1,0,8192;p' +
      'alette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'vsfdf||0|0|Vs. Freedom Force|vsfdf||718,16,0,0,0|maincpu,131072;gfx1,65536;palette,192|maincpu,prg2,1003392783,0,65536,1,0,65536;maincpu,prg1,3343161806,65536,65536,1,0,65536;gfx1,cha2.1,273' +
      '4198256,0,65536,1,0,65536;palette,rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'vstennis||1|0|Vs. Tennis (Japan/USA, set TE A-3)|vsdual||99,0,136,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-te a-3.1d,2374564837,0,8192,1,0,8192;maincpu,mds-t' +
      'e a-2.1c,1593884969,8192,8192,1,0,8192;maincpu,mds-te a-2.1b,1264029964,16384,8192,1,0,8192;maincpu,mds-te a-2.1a,1091137632,24576,8192,1,0,8192;gfx1,mds-te a.2b,2648808604,0,8192,1,0,8192;g' +
      'fx1,mds-te a.2a,1738899470,8192,8192,1,0,8192;sub,mds-te a-3.6d,2978994025,32768,8192,1,0,8192;sub,mds-te a-2.6c,828211576,40960,8192,1,0,8192;sub,mds-te a-2.6b,403787661,49152,8192,1,0,8192' +
      ';sub,mds-te a-2.6a,1352850961,57344,8192,1,0,8192;gfx2,mds-te a.8b,3357446752,0,8192,1,0,8192;gfx2,mds-te a.8a,3642667669,8192,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'vstennisa|vstennis|1|0|Vs. Tennis (Japan/USA, set 2)|vsdual||99,0,136,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-te.1d,4108975264,0,8192,1,0,8192;maincpu,mds-t' +
      'e.1c,2119360344,8192,8192,1,0,8192;maincpu,mds-te.1b,437092506,16384,8192,1,0,8192;maincpu,mds-te.1a,2223220242,24576,8192,1,0,8192;gfx1,mds-te a.2b,2648808604,0,8192,1,0,8192;gfx1,mds-te a.' +
      '2a,1738899470,8192,8192,1,0,8192;sub,mds-te.6d,825340351,32768,8192,1,0,8192;sub,mds-te.6c,655973651,40960,8192,1,0,8192;sub,mds-te.6b,1263412938,49152,8192,1,0,8192;sub,mds-te.6a,3066031623' +
      ',57344,8192,1,0,8192;gfx2,mds-te a.8b,3357446752,0,8192,1,0,8192;gfx2,mds-te a.8a,3642667669,8192,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'vstennisb|vstennis|1|0|Vs. Tennis (Japan/USA, set 3)|vsdual||99,0,136,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,1d,884644130,0,8192,1,0,8192;maincpu,1c,3565635848' +
      ',8192,8192,1,0,8192;maincpu,1b,4007918673,16384,8192,1,0,8192;maincpu,1a,2211208854,24576,8192,1,0,8192;gfx1,2b,2648808604,0,8192,1,0,8192;gfx1,2a,1738899470,8192,8192,1,0,8192;sub,6d,157133' +
      '3792,32768,8192,1,0,8192;sub,6c,357234174,40960,8192,1,0,8192;sub,6b,229154126,49152,8192,1,0,8192;sub,6a,2780590782,57344,8192,1,0,8192;gfx2,8b,3357446752,0,8192,1,0,8192;gfx2,8a,3642667669' +
      ',8192,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'wrecking||1|0|Vs. Wrecking Crew|vsdual||355,248,9,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,wr.1d,2291655097,0,8192,1,0,8192;maincpu,wr.1c,3571211963,8192,8192,1,' +
      '0,8192;maincpu,wr.1b,2397348948,16384,8192,1,0,8192;maincpu,wr.1a,1674987786,24576,8192,1,0,8192;gfx1,wr.2b,1163753388,0,8192,1,0,8192;gfx1,wr.2a,1697861848,8192,8192,1,0,8192;sub,wr.6d,2430' +
      '901479,32768,8192,1,0,8192;sub,wr.6c,2703943493,40960,8192,1,0,8192;sub,wr.6b,60062889,49152,8192,1,0,8192;sub,wr.6a,738857900,57344,8192,1,0,8192;gfx2,wr.8b,1163753388,0,8192,1,0,8192;gfx2,' +
      'wr.8a,1697861848,8192,8192,1,0,8192;palette,rp2c04-0002.pal,4246318686,0,192,1,0,192',
    'balonfgt||1|0|Vs. Balloon Fight (set BF4 A-3)|vsdual||355,0,72,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-bf4 a-3.1d,306751190,0,8192,1,0,8192;maincpu,mds-bf4 ' +
      'a-3.1c,347016770,8192,8192,1,0,8192;maincpu,mds-bf4 a-3.1b,2753608383,16384,8192,1,0,8192;maincpu,mds-bf4 a-3.1a,2620520781,24576,8192,1,0,8192;gfx1,mds-bf4 a-3.2b,4068317856,0,8192,1,0,8192' +
      ';gfx1,mds-bf4 a-3.2a,1994832888,8192,8192,1,0,8192;sub,mds-bf4 a-3.6d,4014915569,32768,8192,1,0,8192;sub,mds-bf4 a-3.6c,347016770,40960,8192,1,0,8192;sub,mds-bf4 a-3.6b,2753608383,49152,8192' +
      ',1,0,8192;sub,mds-bf4 a-3.6a,983941269,57344,8192,1,0,8192;gfx2,mds-bf4 a-3.8b,4068317856,0,8192,1,0,8192;gfx2,mds-bf4 a-3.8a,1994832888,8192,8192,1,0,8192;palette,rp2c04-0003.pal,4251735947' +
      ',0,192,1,0,192',
    'vsmahjng||1|0|Vs. Mahjong (Japan)|vsdual||355,0,128,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mj.1c,3967248159,8192,8192,1,0,8192;maincpu,mj.1b,2891135371,16384,8' +
      '192,1,0,8192;maincpu,mj.1a,1659953038,24576,8192,1,0,8192;gfx1,mj.2b,2645439746,0,8192,1,0,8192;sub,mj.6c,1022235113,40960,8192,1,0,8192;sub,mj.6b,3895730043,49152,8192,1,0,8192;sub,mj.6a,24' +
      '9995045,57344,8192,1,0,8192;gfx2,mj.8b,2645439746,0,8192,1,0,8192;palette,rp2c0x.pal,1222534620,0,192,1,0,192',
    'vsbball||1|0|Vs. Baseball (US, set BA E-1)|vsdual||355,165,176,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-ba__1d_e-1.1d,2127008444,0,8192,1,0,8192;maincpu,mds-' +
      'ba__1c_e-1.1c,3056728234,8192,8192,1,0,8192;maincpu,mds-ba__1b_e-1.1b,3361125466,16384,8192,1,0,8192;maincpu,mds-ba__1a_e-1.1a,112675864,24576,8192,1,0,8192;gfx1,mds-ba__2b_e.2b,1073266371,0' +
      ',8192,1,0,8192;gfx1,mds-ba__2a_e.2a,330435837,8192,8192,1,0,8192;sub,mds-ba__6d_e-1.6d,214245983,32768,8192,1,0,8192;sub,mds-ba__6c_e-1.6c,2555817056,40960,8192,1,0,8192;sub,mds-ba__6b_e-1.6' +
      'b,3509661283,49152,8192,1,0,8192;sub,mds-ba__6a_e-1.6a,672766797,57344,8192,1,0,8192;gfx2,mds-ba__8b_e.8b,1073266371,0,8192,1,0,8192;gfx2,mds-ba__8a_e.8a,330435837,8192,8192,1,0,8192;palette' +
      ',rp2c04-0001.pal,2787721130,0,192,1,0,192',
    'vsbballj|vsbball|1|0|Vs. Baseball (Japan, set BA A-3)|vsdual||355,165,176,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-ba a-3.1d,3795113481,0,8192,1,0,8192;mainc' +
      'pu,mds-ba a-3.1c,3390739857,8192,8192,1,0,8192;maincpu,mds-ba a-3.1b,1356986063,16384,8192,1,0,8192;maincpu,mds-ba a-3.1a,4153859931,24576,8192,1,0,8192;gfx1,mds-ba a.2b,2442217424,0,8192,1,' +
      '0,8192;gfx1,mds-ba a.2a,1065278208,8192,8192,1,0,8192;sub,mds-ba a-3.6d,1857676142,32768,8192,1,0,8192;sub,mds-ba a-3.6c,3701791861,40960,8192,1,0,8192;sub,mds-ba a-3.6b,1187999620,49152,819' +
      '2,1,0,8192;sub,mds-ba a-3.6a,1287400620,57344,8192,1,0,8192;gfx2,mds-ba a.8b,2442217424,0,8192,1,0,8192;gfx2,mds-ba a.8a,1065278208,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,19' +
      '2,1,0,192',
    'vsbballja|vsbball|1|0|Vs. Baseball (Japan, set BA A-2)|vsdual||355,165,176,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-ba a-2.1d,4085386096,0,8192,1,0,8192;main' +
      'cpu,mds-ba a-2.1c,972799784,8192,8192,1,0,8192;maincpu,mds-ba a-2.1b,2973203218,16384,8192,1,0,8192;maincpu,mds-ba a-2.1a,150647623,24576,8192,1,0,8192;gfx1,mds-ba a.2b,2442217424,0,8192,1,0' +
      ',8192;gfx1,mds-ba a.2a,1065278208,8192,8192,1,0,8192;sub,mds-ba a-2.6d,3331678640,32768,8192,1,0,8192;sub,mds-ba a-2.6c,399624761,40960,8192,1,0,8192;sub,mds-ba a-2.6b,927471872,49152,8192,1' +
      ',0,8192;sub,mds-ba a-2.6a,2756705355,57344,8192,1,0,8192;gfx2,mds-ba a.8b,2442217424,0,8192,1,0,8192;gfx2,mds-ba a.8a,1065278208,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,192,1' +
      ',0,192',
    'vsbballjb|vsbball|1|0|Vs. Baseball (Japan, set BA A-1)|vsdual||355,165,176,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-ba a-1.1d,1841042075,0,8192,1,0,8192;main' +
      'cpu,mds-ba a-1.1c,711478074,8192,8192,1,0,8192;maincpu,mds-ba a-1.1b,2090923797,16384,8192,1,0,8192;maincpu,mds-ba a-1.1a,2456532220,24576,8192,1,0,8192;gfx1,mds-ba a.2b,2442217424,0,8192,1,' +
      '0,8192;gfx1,mds-ba a.2a,1065278208,8192,8192,1,0,8192;sub,mds-ba a-1.6d,3577011364,32768,8192,1,0,8192;sub,mds-ba a-1.6c,1938836412,40960,8192,1,0,8192;sub,mds-ba a-1.6b,2081621796,49152,819' +
      '2,1,0,8192;sub,mds-ba a-1.6a,3644327950,57344,8192,1,0,8192;gfx2,mds-ba a.8b,2442217424,0,8192,1,0,8192;gfx2,mds-ba a.8a,1065278208,8192,8192,1,0,8192;palette,rp2c04-0001.pal,2787721130,0,19' +
      '2,1,0,192',
    'iceclmrd||1|0|Vs. Ice Climber Dual (set IC4-4 A-1)|vsdual||355,0,0,0,0|maincpu,32768;gfx1,16384;sub,65536;gfx2,16384;palette,192|maincpu,mds-ic4-4 a.1d,2497911165,0,8192,1,0,8192;maincpu,mds' +
      '-ic4-4 a.1c,2991784222,8192,8192,1,0,8192;maincpu,mds-ic4-4 a-1.1b,4084815988,16384,8192,1,0,8192;maincpu,mds-ic4-4 a.1a,155985004,24576,8192,1,0,8192;gfx1,mds-ic4-4 a.2b,856973492,0,8192,1,' +
      '0,8192;gfx1,mds-ic4-4 a.2a,1321488307,8192,8192,1,0,8192;sub,mds-ic4-4 a.6d,2497911165,32768,8192,1,0,8192;sub,mds-ic4-4 a.6c,2991784222,40960,8192,1,0,8192;sub,mds-ic4-4 a.6b,787071481,4915' +
      '2,8192,1,0,8192;sub,mds-ic4-4 a.6a,155985004,57344,8192,1,0,8192;gfx2,mds-ic4-4 a.8b,856973492,0,8192,1,0,8192;gfx2,mds-ic4-4 a.8a,1321488307,8192,8192,1,0,8192;palette,rp2c04-0004.pal,20437' +
      '7677,0,192,1,0,192',
    'chboxing||2|0|Champion Boxing|chboxing||0,63,255,0,0|maincpu,65536|maincpu,cb6105.bin,1129410350,0,16384,1,0,16384;maincpu,cb6106.bin,1709360976,16384,16384,1,0,16384;maincpu,cb6107.bin,3271' +
      '091490,32768,8192,1,0,8192',
    'chwrestl||2|0|Champion Pro Wrestling|chwrestl||5033,191,255,0,0|maincpu,131072|maincpu,5732,2766422896,0,16384,1,0,16384;maincpu,5733,1330197816,16384,16384,1,0,16384;maincpu,5734,3650839297' +
      ',32768,16384,1,0,16384',
    'dokidoki||2|0|Doki Doki Penguin Land|dokidoki||0,191,255,0,0|maincpu,65536|maincpu,epr-7356.ic1,2506460209,0,16384,1,0,16384;maincpu,epr-7357.ic2,3906710917,16384,16384,1,0,16384;maincpu,epr' +
      '-7358.ic3,3337775883,32768,16384,1,0,16384',
    'aladmdb||3|0|Aladdin (bootleg of Mega Drive version)|aladmdb||0,255,255,0,0|maincpu,4194304;mcu,8192|maincpu,m1.bin,1579577828,1,524288,2,0,524288;maincpu,m2.bin,338297702,0,524288,2,0,52428' +
      '8;maincpu,m3.bin,267315993,1048577,524288,2,0,524288;maincpu,m4.bin,3161532001,1048576,524288,2,0,524288;mcu,pic16c57.bin,4083019111,0,8192,1,0,8192',
    'sonic2mb||3|0|Sonic The Hedgehog 2 (bootleg of Mega Drive version)|sonic2mb||0,226,255,0,0|maincpu,4194304|maincpu,m1,2067835428,1,524288,2,0,524288;maincpu,m2,2226386776,0,524288,2,0,524288',
    'sonic3mb||3|0|Sonic The Hedgehog 3 (bootleg of Mega Drive version)|sonic3mb||0,31,0,0,0|maincpu,4194304|maincpu,sonic3-4.bin,3073477560,0,524288,2,0,524288;maincpu,sonic3-3.bin,412632991,1,5' +
      '24288,2,0,524288;maincpu,sonic3-2.bin,35860293,1048576,524288,2,0,524288;maincpu,sonic3-1.bin,3470980729,1048577,524288,2,0,524288',
    'barek2mb||3|0|Bare Knuckle II (bootleg of Mega Drive version)|barek2||0,255,255,0,0|maincpu,2097152;mcu,4096|maincpu,m1.bin,471836440,1,524288,2,0,524288;maincpu,m2.bin,1508772101,0,524288,2' +
      ',0,524288;maincpu,m3.bin,1858449245,1048577,524288,2,0,524288;maincpu,m4.bin,3636862477,1048576,524288,2,0,524288;mcu,bk_pic16c57rcp.bin,1128976823,0,4096,1,0,4096',
    'jparkmb||3|0|Jurassic Park (bootleg of Mega Drive version)|jparkmb||0,255,255,0,0|maincpu,4194304;mcu,8192|maincpu,f24.bin,3185070546,0,524288,2,0,524288;maincpu,f23.bin,2378591345,1,524288,' +
      '2,0,524288;maincpu,f22.bin,909344006,1048576,524288,2,0,524288;maincpu,f21.bin,1860070251,1048577,524288,2,0,524288;mcu,pic16c57.bin,1090649922,0,8192,1,0,8192',
    'barekch||3|0|Bare Knuckle (scrambled bootleg of Mega Drive version)|barekch||0,255,255,0,0|maincpu,4194304|maincpu,1.u1,2702816751,1,131072,2,0,131072;maincpu,2.u2,2102055542,0,131072,2,0,13' +
      '1072;maincpu,3.u3,2942996770,262145,131072,2,0,131072;maincpu,4.u4,2552517508,262144,131072,2,0,131072',
    'bk3ssrmb||3|0|Bare Knuckle III / Sunset Riders (scrambled bootleg of Mega Drive versions)|bk3ssrmb||0,248,255,0,0|maincpu,4194304|maincpu,1.u15,302664548,0,524288,2,0,524288;maincpu,5.u14,51' +
      '5253715,1,524288,2,0,524288;maincpu,2.u13,2940442245,1048576,524288,2,0,524288;maincpu,6.u12,617815570,1048577,524288,2,0,524288;maincpu,3.u11,3752182904,2097152,524288,2,0,524288;maincpu,7.' +
      'u10,3148129669,2097153,524288,2,0,524288;maincpu,4.u9,3857820567,3145728,262144,2,0,262144;maincpu,8.u8,854462536,3145729,262144,2,0,262144',
    'srssf2mb||3|0|Sunset Riders / Super Street Fighter II - The New Challengers (scrambled bootleg of Mega Drive versions)|srssf2mb||0,248,255,0,0|maincpu,7340032|maincpu,1.u15,3020522186,0,2621' +
      '44,2,0,262144;maincpu,3.u14,2175571712,1,262144,2,0,262144;maincpu,2.u13,3857820567,524288,262144,2,0,262144;maincpu,4.u12,854462536,524289,262144,2,0,262144;maincpu,ys104-01.u5,90040971,104' +
      '8576,2097152,1,0,2097152;maincpu,ys104-02.u6,1875873205,3145728,2097152,1,0,2097152;maincpu,ys104-03.u7,124900720,5242880,2097152,1,0,2097152',
    'ssf2mdb||3|0|Super Street Fighter II - The New Challengers (scrambled bootleg of Mega Drive version)|ssf2mdb||0,255,251,0,0|maincpu,5242880|maincpu,rom_a,1500669217,0,2097152,2,0,2097152;mai' +
      'ncpu,rom_b,2108511552,1,2097152,2,0,2097152;maincpu,rom_c,3736372772,4194304,524288,2,0,524288;maincpu,rom_d,3114232411,4194305,524288,2,0,524288',
    'barek3mb||3|0|Bare Knuckle III (scrambled bootleg of Mega Drive version)|barek3||0,255,255,0,0|maincpu,4194304|maincpu,6.u19,769758489,0,524288,2,0,524288;maincpu,3.u18,3683651202,1,524288,2' +
      ',0,524288;maincpu,4.u15,1666430129,1048576,524288,2,0,524288;maincpu,1.u14,617815570,1048577,524288,2,0,524288;maincpu,5.u17,267097935,2097152,524288,2,0,524288;maincpu,2.u16,3148129669,2097' +
      '153,524288,2,0,524288',
    'contrambc||3|0|Contra (Conny bootleg of Mega Drive version)|conny||8781824,255,255,0,0|maincpu,4194304|maincpu,rom.m3,2567930445,0,524288,2,0,524288;maincpu,rom.m6,2877548437,1,524288,2,0,52' +
      '4288;maincpu,rom.m2,683266473,1048576,524288,2,0,524288;maincpu,rom.m5,479390705,1048577,524288,2,0,524288',
    'sidepmbc||3|0|Side Pocket (Conny bootleg of Mega Drive version)|conny||9043969,255,255,0,0|maincpu,4194304|maincpu,rom1.bin,3706727881,0,524288,2,0,524288;maincpu,rom2.bin,2964409333,1,52428' +
      '8,2,0,524288',
    '3in1mbc||3|0|Gunstar Heroes / Snake Rattle n'' Roll / Joe & Mac (Conny bootleg of Mega Drive versions)|conny3in1||8912897,255,255,0,0|maincpu,4194304|maincpu,rom6.bin,2117286966,1048576,52428' +
      '8,2,0,524288;maincpu,rom3.bin,2117852886,1048577,524288,2,0,524288;maincpu,rom4.bin,1873779149,2097152,524288,2,0,524288;maincpu,rom1.bin,2815602105,2097153,524288,2,0,524288;maincpu,rom5.bi' +
      'n,4167694150,3145728,524288,2,0,524288;maincpu,rom2.bin,3730889314,3145729,524288,2,0,524288',
    'barek3mbc||3|0|Bare Knuckle III (Conny bootleg of Mega Drive version)|conny||8519680,255,255,0,0|maincpu,4194304|maincpu,rom6.bin,2700726109,0,524288,2,0,524288;maincpu,rom3.bin,3065958239,1' +
      ',524288,2,0,524288;maincpu,rom5.bin,3572835667,1048576,524288,2,0,524288;maincpu,rom2.bin,208514734,1048577,524288,2,0,524288;maincpu,rom4.bin,1318187231,2097152,524288,2,0,524288;maincpu,ro' +
      'm1.bin,2917406315,2097153,524288,2,0,524288',
    'mickeycmb||3|0|The Great Hongyun Shu 1996 (Conny bootleg of Mega Drive version)|conny||9175041,255,255,0,0|maincpu,4194304|maincpu,rom6.bin,2074800712,0,524288,2,0,524288;maincpu,rom3.bin,24' +
      '59645867,1,524288,2,0,524288;maincpu,rom5.bin,315531937,1048576,524288,2,0,524288;maincpu,rom2.bin,2564033952,1048577,524288,2,0,524288;maincpu,rom4.bin,1315393028,2097152,524288,2,0,524288;' +
      'maincpu,rom1.bin,1145836086,2097153,524288,2,0,524288',
    'mp_sonic|megaplay|4|0|Sonic The Hedgehog (Mega Play)|mp_sonic||0,255,253,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,ep15177.ic2,2743709755,0,262144,2,0,262144;maincpu,ep15176' +
      '.ic1,3514879009,1,262144,2,0,262144;instructions,ep15175-01.ic3,2569300105,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_gaxe2|megaplay|4|0|Golden Axe II (Mega Play) (Rev B)|mp_gaxe2||0,255,245,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,ep15179b.ic2,14252932,0,262144,2,0,262144;maincpu,ep151' +
      '78b.ic1,782595803,1,262144,2,0,262144;instructions,ep15175-02b.ic3,809088595,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_gaxe2a|mp_gaxe2|4|0|Golden Axe II (Mega Play)|mp_gaxe2||0,255,245,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,epr-15179.ic2,3546225205,0,262144,2,0,262144;maincpu,epr-15178' +
      '.ic1,745237366,1,262144,2,0,262144;instructions,epr-15175-02.ic3,3486023569,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_gslam|megaplay|4|0|Grand Slam (Mega Play)|mp_gslam||0,255,252,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,epr-15181.ic2,1680095169,0,262144,2,0,262144;maincpu,epr-15180.ic1' +
      ',1941653745,1,262144,2,0,262144;instructions,epr-15175-03.ic3,1894390508,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_twcup|megaplay|4|0|Tecmo World Cup (Mega Play)|mp_twc||0,255,249,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,ep15183.ic2,2340010081,0,262144,2,0,262144;maincpu,ep15182.ic1,' +
      '3951240643,1,262144,2,0,262144;instructions,ep15175-04.ic3,4210540592,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_sor2|megaplay|4|0|Streets of Rage II (Mega Play)|mp_sor2||1,255,253,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,mpr-15425.ic1,3445847727,0,2097152,1,0,2097152;instructions,' +
      'epr-15175-05.ic2,502609020,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_bio|megaplay|4|0|Bio-hazard Battle (Mega Play)|mp_bio||1,255,255,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,mpr-15699-f.ic1,1259942441,0,1048576,1,0,1048576;instructions,e' +
      'pr-15175-06.ic2,519458369,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_soni2|megaplay|4|0|Sonic The Hedgehog 2 (Mega Play)|mp_soni2||1,255,253,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,mpr-16011.ic1,1031534986,0,1048576,1,0,1048576;instructi' +
      'ons,epr-15175-07.ic1,3143591920,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_shnb3|megaplay|4|0|Shinobi III (Mega Play)|mp_shnb3||1,255,253,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,mpr-16197.ic1,1209410401,0,1048576,1,0,1048576;instructions,epr-1' +
      '5175-09.ic2,1649730650,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_gunhe|megaplay|4|0|Gunstar Heroes (Mega Play)|mp_gunhe||1,255,253,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,mpr-16390.ic1,3647186760,0,1048576,1,0,1048576;instructions,ep' +
      'r-15175-10.ic2,3840967219,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_mazin|megaplay|4|0|Mazin Wars / Mazin Saga (Mega Play)|mp_mazin||1,255,253,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,mpr-16460.ic1,3915602563,0,1048576,1,0,1048576;instru' +
      'ctions,epr-15175-11.ic2,3143962912,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mp_col3|megaplay|4|0|Columns III (Mega Play)|mp_col3||0,255,255,0,0|maincpu,4194304;instructions,32768;bios,131072|maincpu,3.ic2,2707431989,0,262144,2,0,262144;maincpu,2.ic1,2577084390,1,262' +
      '144,2,0,262144;instructions,1.ic3,3670654865,0,32768,1,0,32768;bios,ep15294.ic2,2861417176,0,131072,1,0,131072',
    'mt_beast|megatech|5|0|Altered Beast (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12538.ic1,1005206990,0,524288,1,0,524288;maincpu,epr-12368-01.ic2,1087045768,3145' +
      '729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_shar2|megatech|5|0|Space Harrier II (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp11934.ic1,2469243401,0,524288,1,0,524288;maincpu,epr-12368-02.ic2,3240740460,3' +
      '145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_stbld|megatech|5|0|Super Thunder Blade (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp11996f.ic1,2471871310,0,524288,1,0,524288;maincpu,epr-12368-03.ic2,46377686' +
      '1,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_ggolf|megatech|5|0|Great Golf (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp11129f.ic1,3328253060,0,131072,1,0,131072;maincpu,epr-12368-04.ic2,165919' +
      '7339,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_gsocr|megatech|5|0|Great Soccer (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp10747f.ic1,2633316099,0,131072,1,0,131072,1913727861;maincpu,epr-12368-05.ic2,3132' +
      '694476,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_orun|megatech|5|0|Out Run (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-11078.ic1,1435097298,0,262144,1,0,262144;maincpu,epr-12368-06.ic2,335172509' +
      '7,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_asyn|megatech|5|0|Alien Syndrome (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-11194.ic1,1287724537,0,262144,1,0,262144;maincpu,epr-12368-07.ic2,35' +
      '1576443,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_shnbi|megatech|5|0|Shinobi (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp11706.ic1,208645198,0,262144,1,0,262144;maincpu,epr-12368-08.ic2,272237657,3' +
      '145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_fz|megatech|5|0|Fantasy Zone (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-10118.ic1,1708647648,0,131072,1,0,131072;maincpu,epr-12368-09.bin,926755' +
      '440,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_aftrb|megatech|5|0|After Burner (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp11271.ic1,479534990,0,524288,1,0,524288;maincpu,epr-12368-10.ic2,712816' +
      '016,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_tfor2|megatech|5|0|Thunder Force II MD (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12559.ic1,2962472675,0,524288,1,0,524288;maincpu,epr-12368-11.ic2,410953281' +
      '3,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_astro|megatech|5|0|Astro Warrior (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,ep13817.ic2,698137460,0,131072,1,0,131072;maincpu,epr-12368-13.ic1,10774' +
      '64017,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_gfoot|megatech|5|0|Great Football (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-10576f.ic1,542474847,0,131072,1,0,131072;maincpu,epr-12368-19.ic2,3' +
      '799823226,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_lastb|megatech|5|0|Last Battle (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12578f.ic1,1393660320,0,524288,1,0,524288;maincpu,epr-12368-20.ic2,3785825425,31457' +
      '29,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_wcsoc|megatech|5|0|World Championship Soccer (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12607b.ic1,3159956272,0,524288,1,0,524288;maincpu,epr-12368-21.ic2,42' +
      '919019,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_tetri|megatech|5|0|Tetris (Mega-Tech)|megatech||0,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-12356f.ic1,510771616,1,131072,2,0,131072;maincpu,mpr-12357f.ic2,3576472732,0,131072,2,' +
      '0,131072;maincpu,epr-12368-22.ic3,471557224,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_gng|megatech|5|0|Ghouls''n Ghosts (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12605.ic1,275170987,0,131072,1,0,131072;maincpu,mpr12606.ic2,3502143351,524288,13' +
      '1072,1,0,524288;maincpu,mpr12606.ic2,3502143351,131072,393216,1,131072,524288;maincpu,epr-12368-23.ic3,2128971078,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_shang|megatech|5|0|Super Hang-On (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-12640.ic1,803393378,0,524288,1,0,524288;maincpu,epr-12368-24.ic2,1814935523,314' +
      '5729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_gaxe|megatech|5|0|Golden Axe (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,12806.ic1,1128622112,0,524288,1,0,524288;maincpu,epr-12368-25.ic2,520613160,3145729,327' +
      '68,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_fwrld|megatech|5|0|Forgotten Worlds (Mega-Tech)|megatech||0,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-12672-h.ic1,3505284148,0,524288,1,0,524288;maincpu,epr-12368-26.ic2,11767453' +
      '31,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_mystd|megatech|5|0|Mystic Defender (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12707.1,1328304445,0,524288,1,0,524288;maincpu,epr-12368-27.ic2,3405016952,3145' +
      '729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_revsh|megatech|5|0|The Revenge of Shinobi (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12675.ic1,1730813261,0,524288,1,0,524288;maincpu,epr-12368-28.ic2,221298' +
      '398,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_parlg|megatech|5|0|Parlour Games (Mega-Tech, SMS based)|megatech||2,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp11404.ic1,3761301100,0,131072,1,0,131072;maincpu,epr-12368-29.ic2,1396' +
      '789736,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_tgolf|megatech|5|0|Arnold Palmer Tournament Golf (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-12645f.ic1,3229546706,0,524288,1,0,524288;maincpu,epr-12368-31.' +
      'ic2,816807498,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_srbb|megatech|5|0|Super Real Basketball (Mega-Tech)|megatech||0,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-12904f.ic1,1128718618,0,524288,1,0,524288;maincpu,epr-12368-32.ic2,41446' +
      '84222,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_tlbba|megatech|5|0|Tommy Lasorda Baseball (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp12706.ic1,2298552655,0,524288,1,0,524288;maincpu,epr-12368-35.ic2,174036' +
      '6978,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_cols|megatech|5|0|Columns (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13193-t.ic1,2356612655,0,524288,1,0,524288;maincpu,epr-12368-36.ic3,2763168684,3145729,3' +
      '2768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_eswat|megatech|5|0|Cyber Police ESWAT: Enhanced Special Weapons and Tactics (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13192-h.ic1,2197051631,0,524288,1,0,52' +
      '4288;maincpu,epr-12368-38.ic2,1137005211,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_smgp|megatech|5|0|Super Monaco GP (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,13250.ic1,412846175,0,524288,1,0,524288;maincpu,epr-12368-39.ic2,1689505317,314572' +
      '9,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_mwalk|megatech|5|0|Michael Jackson''s Moonwalker (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13285a.ic1,412423908,0,524288,1,0,524288;maincpu,epr-12368-40.ic2,' +
      '75642764,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_crack|megatech|5|0|Crack Down (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13578a-s.ic1,603035795,0,524288,1,0,524288;maincpu,epr-12368-41.ic2,806661356,314572' +
      '9,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_shado|megatech|5|0|Shadow Dancer (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-13571-s.ic1,1453495056,0,524288,1,0,524288;maincpu,epr-12368-43.ic2,286706631,3' +
      '145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_arrow|megatech|5|0|Arrow Flash (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr13396h.ic1,152184547,0,524288,1,0,524288;maincpu,epr-12368-44.ic2,3864200797,31457' +
      '29,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_astrm|megatech|5|0|Alien Storm (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13941.ic1,3608887014,0,524288,1,0,524288;maincpu,epr-12368-47.ic2,838559805,3145729' +
      ',32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_wwar|megatech|5|0|Wrestle War (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-14025-f.ic1,652777982,0,524288,1,0,524288;maincpu,epr-12368-48.ic2,629242818,31457' +
      '29,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_bbros|megatech|5|0|Bonanza Bros. (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-13905a.ic1,1835104576,0,524288,1,0,524288;maincpu,epr-12368-49.ic2,3306167714,3' +
      '145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_srage|megatech|5|0|Streets of Rage (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-14125-s.ic1,3679110982,0,524288,1,0,524288;maincpu,epr-12368-51.ic2,123678488' +
      '4,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_sonic|megatech|5|0|Sonic The Hedgehog (Mega-Tech, set 1)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13913.ic1,1208699740,0,524288,1,0,524288;maincpu,epr-12368-52.ic2,178' +
      '5319948,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_sonia|mt_sonic|5|0|Sonic The Hedgehog (Mega-Tech, set 2)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp13933.ic1,326586372,0,524288,1,0,524288;maincpu,epr-12368-52.ic2,1785' +
      '319948,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_fshrk|megatech|5|0|Fire Shark (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp14341.ic1,81157820,0,524288,1,0,524288;maincpu,epr-12368-53.ic2,1336283204,3145729,3' +
      '2768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_spman|megatech|5|0|Spider-Man vs The Kingpin (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp14027-sm.ic1,3804269062,0,524288,1,0,524288;maincpu,epr-12368-54.ic2,' +
      '817269128,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_calga|megatech|5|0|California Games (Mega-Tech)|megatech||0,127,161,0,0|maincpu,4194304;bios,32768|maincpu,epr-14494.ic1,3420818203,1,262144,2,0,262144;maincpu,epr-14495.ic2,3415568207,0,' +
      '262144,2,0,262144;maincpu,epr-12368-55.ic3,1870518517,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_gaxe2|megatech|5|0|Golden Axe II (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp14272.ic1,3564653742,0,524288,1,0,524288;maincpu,epr-12368-57.ic2,3701163059,3145' +
      '729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_stf|megatech|5|0|Joe Montana II: Sports Talk Football (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp14356a-f.ic1,550449910,0,1048576,1,0,1048576;maincpu,epr-123' +
      '68-58.ic2,3705827470,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_mlh|megatech|5|0|Mario Lemieux Hockey (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-14376-h.ic1,2862344318,0,524288,1,0,524288;maincpu,epr-12368-59.ic2,183341' +
      '5736,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_kcham|megatech|5|0|Kid Chameleon (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp14557.ic1,3785918884,0,1048576,1,0,1048576;maincpu,epr-12368-60.ic2,2833559320,31' +
      '45729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_tout|megatech|5|0|Turbo Outrun (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mpr-14674.ic1,1161237154,0,524288,1,0,524288;maincpu,epr-12368-61.ic2,1252045474,3145' +
      '729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'mt_soni2|megatech|5|0|Sonic The Hedgehog 2 (Mega-Tech)|megatech||1,127,161,0,0|maincpu,4194304;bios,32768|maincpu,mp15000a-f.ic1,1738455881,0,1048576,1,0,1048576;maincpu,epr-12368-62.ic2,346' +
      '576495,3145729,32768,2,0,32768;bios,epr-12664.20,4145976614,0,32768,1,0,32768',
    'pc_tenis|playch10|6|0|Tennis (PlayChoice-10)|init_pc_hrz||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,te-u3,1764288800,49152,8192,1,0,8192;mainc' +
      'pu,te-u1,2335063681,0,16384,1,0,16384;maincpu,te-u1,2335063681,16384,16384,1,0,16384;chr,te-u2,976536667,0,8192,1,0,8192;key,security.prm,3167331470,0,16,1,0,16;bios,playch10,3576668282,0,16' +
      '384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,' +
      'playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_mario|playch10|6|0|Mario Bros. (PlayChoice-10)|init_pc_hrz||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,ma-u3,2754004416,49152,8192,1,0,8192;' +
      'maincpu,ma-u1,1979099635,0,16384,1,0,16384;maincpu,ma-u1,1979099635,16384,16384,1,0,16384;chr,ma-u2,284652597,0,8192,1,0,8192;key,security.prm,2030069301,0,16,1,0,16;bios,playch10,3576668282' +
      ',0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;' +
      'prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_bball|playch10|6|0|Baseball (PlayChoice-10)|init_pc_hrz||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,ba-u3,109451789,49152,8192,1,0,8192;main' +
      'cpu,ba-u1,970062339,0,16384,1,0,16384;maincpu,ba-u1,970062339,16384,16384,1,0,16384;chr,ba-u2,3454475138,0,8192,1,0,8192;key,security.prm,2034290628,0,16,1,0,16;bios,playch10,3576668282,0,16' +
      '384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,' +
      'playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_bfght|playch10|6|0|Balloon Fight (PlayChoice-10)|init_pc_hrz||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,bf-u3,2845087044,49152,8192,1,0,819' +
      '2;maincpu,bf-u1,1465832190,0,16384,1,0,16384;maincpu,bf-u1,1465832190,16384,16384,1,0,16384;chr,bf-u2,3326255583,0,8192,1,0,8192;key,security.prm,3191620347,0,16,1,0,16;bios,playch10,3576668' +
      '282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,81' +
      '92;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ebike|playch10|6|0|Excitebike (PlayChoice-10)|init_playch10||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,u3eb,2414929799,49152,8192,1,0,8192;' +
      'maincpu,u1eb,982841867,0,16384,1,0,16384;maincpu,u1eb,982841867,16384,16384,1,0,16384;chr,u2eb,3858179073,0,8192,1,0,8192;key,security.prm,2686859088,0,16,1,0,16;bios,playch10,3576668282,0,1' +
      '6384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom' +
      ',playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_golf|playch10|6|0|Golf (PlayChoice-10)|init_pc_hrz||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,gf-u3,2284710535,49152,8192,1,0,8192;maincpu,' +
      'gf-u1,4183960570,0,16384,1,0,16384;maincpu,gf-u1,4183960570,16384,16384,1,0,16384;chr,gf-u2,4285515664,0,8192,1,0,8192;key,security.prm,752455414,0,16,1,0,16;bios,playch10,3576668282,0,16384' +
      ',1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,pla' +
      'ych10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_kngfu|playch10|6|0|Kung Fu (PlayChoice-10)|init_playch10||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,sx-u3,3939965822,49152,8192,1,0,8192;ma' +
      'incpu,sx-u1,85342046,0,32768,1,0,32768;chr,sx-u2,1124813220,0,8192,1,0,8192;key,security.prm,2707980033,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,1' +
      '92,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch' +
      '10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_smb|playch10|6|0|Super Mario Bros. (PlayChoice-10)|init_playch10||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,u3sm,1264546173,49152,8192,1,0,' +
      '8192;maincpu,u1sm,1559578835,0,32768,1,0,32768;chr,u2sm,2256228781,0,8192,1,0,8192;key,security.prm,3179468661,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534' +
      '620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom' +
      ',playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_vball|playch10|6|0|Volley Ball (PlayChoice-10)|init_playch10||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,vb-u3,2432972110,49152,8192,1,0,819' +
      '2;maincpu,vb-u1,891448217,0,32768,1,0,32768;chr,vb-u2,605412578,0,8192,1,0,8192;key,security.prm,4144072255,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620' +
      ',0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,pl' +
      'aych10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_1942|playch10|6|0|1942 (PlayChoice-10)|init_pc_hrz||0,64,63,0,0|bios,65536;maincpu,32768;chr,8192;key,16;menu,24576;prom,768;palette,192|bios,u3,1096517639,49152,8192,1,0,8192;maincpu,u1,' +
      '3303587914,0,32768,1,0,32768;chr,u2,53975926,0,8192,1,0,8192;key,security.prm,696859775,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,' +
      'playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,25' +
      '6,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_duckh|playch10|6|0|Duck Hunt (PlayChoice-10)|init_pc_gun||0,64,63,0,0|bios,65536;maincpu,32768;chr,16384;key,16;menu,24576;prom,768;palette,192|bios,u3,798934470,49152,8192,1,0,8192;mainc' +
      'pu,u1,2429182317,0,16384,1,0,16384;maincpu,u1,2429182317,16384,16384,1,0,16384;chr,u2,1308925443,0,8192,1,0,8192;key,security.prm,2362878678,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,' +
      '16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10' +
      ',3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_hgaly|playch10|6|0|Hogan''s Alley (PlayChoice-10)|init_pc_gun||0,64,63,0,0|bios,65536;maincpu,32768;chr,16384;key,16;menu,24576;prom,768;palette,192|bios,ha-u3,2723303808,49152,8192,1,0,81' +
      '92;maincpu,ha-u1,2305011310,0,16384,1,0,16384;maincpu,ha-u1,2305011310,16384,16384,1,0,16384;chr,ha-u2,1576284100,0,8192,1,0,8192;key,security.prm,1522930977,0,16,1,0,16;bios,playch10,357666' +
      '8282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8' +
      '192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_wgnmn|playch10|6|0|Wild Gunman (PlayChoice-10)|init_pc_gun||0,64,63,0,0|bios,65536;maincpu,32768;chr,16384;key,16;menu,24576;prom,768;palette,192|bios,wg-u3,3658002405,49152,8192,1,0,8192' +
      ';maincpu,wg-u1,949575899,0,16384,1,0,16384;maincpu,wg-u1,949575899,16384,16384,1,0,16384;chr,wg-u2,2782939222,0,8192,1,0,8192;key,security.prm,3740276131,0,16,1,0,16;bios,playch10,3576668282' +
      ',0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;' +
      'prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_grdus|playch10|6|0|Gradius (PlayChoice-10)|init_pcaboard||3,64,63,0,0|bios,65536;maincpu,32768;chr,32768;key,16;menu,24576;prom,768;palette,192|bios,gr-u4,668426592,49152,8192,1,0,8192;ma' +
      'incpu,gr-u2,2861992092,0,32768,1,0,32768;chr,gr-u3,3734387692,0,32768,1,0,32768;key,security.prm,3101015946,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620' +
      ',0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,pl' +
      'aych10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_grdue|pc_grdus|6|0|Gradius (PlayChoice-10, older)|init_pcaboard||3,64,63,0,0|bios,65536;maincpu,32768;chr,32768;key,16;menu,24576;prom,768;palette,192|bios,gr-u4,668426592,49152,8192,1,0,' +
      '8192;maincpu,gr-u1e,2449778269,0,32768,1,0,32768;chr,gr-u3,3734387692,0,32768,1,0,32768;key,security.prm,3101015946,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,12' +
      '22534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256' +
      ';prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_tkfld|playch10|6|0|Track & Field (PlayChoice-10)|init_pcaboard||3,64,63,0,0|bios,65536;maincpu,32768;chr,32768;key,16;menu,24576;prom,768;palette,192|bios,u4tr,1880641495,49152,8192,1,0,8' +
      '192;maincpu,u2tr,3616939521,0,32768,1,0,32768;chr,u3tr,62897227,0,32768,1,0,32768;key,security.prm,506363678,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,122253462' +
      '0,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,p' +
      'laych10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_pwrst|playch10|6|0|Pro Wrestling (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,pw-u4,251909915,49152,8192,1,0,8192;mainc' +
      'pu,pw-u1,1648542414,0,32768,1,0,32768;maincpu,pw-u1,1648542414,32768,32768,1,0,32768;maincpu,pw-u2,4016742780,65536,65536,1,0,65536;key,security.prm,1282111875,0,16,1,0,16;bios,playch10,3576' +
      '668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0' +
      ',8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_trjan|playch10|6|0|Trojan (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,tj-u4,277044765,49152,8192,1,0,8192;maincpu,tj-u' +
      '1,861671010,0,65536,1,0,65536;maincpu,tj-u2,3235760030,65536,65536,1,0,65536;key,security.prm,350189359,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,1' +
      '92,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch' +
      '10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_cvnia|playch10|6|0|Castlevania (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,u4cv,2731811933,49152,8192,1,0,8192;maincpu' +
      ',u1cv,2916416594,0,65536,1,0,65536;maincpu,u2cv,2022040935,65536,65536,1,0,65536;key,security.prm,2107830341,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,122253462' +
      '0,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,p' +
      'laych10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_dbldr|playch10|6|0|Double Dribble (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,dw-u4,1342631672,49152,8192,1,0,8192;mai' +
      'ncpu,dw-u1,2027982433,0,65536,1,0,65536;maincpu,dw-u2,2874494174,65536,65536,1,0,65536;key,security.prm,2606713810,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,122' +
      '2534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;' +
      'prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_rnatk|playch10|6|0|Rush''n Attack (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,ra-u4,3953885068,49152,8192,1,0,8192;main' +
      'cpu,ra-u1,1449178022,0,65536,1,0,65536;maincpu,ra-u2,706464313,65536,65536,1,0,65536;key,security.prm,526751410,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,122253' +
      '4620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;pro' +
      'm,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_rygar|playch10|6|0|Rygar (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,ry-u4,1900611355,49152,8192,1,0,8192;maincpu,ry-u' +
      '1,2855163068,0,65536,1,0,65536;maincpu,ry-u2,2160792971,65536,65536,1,0,65536;key,security.prm,3063089579,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0' +
      ',192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,play' +
      'ch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_cntra|playch10|6|0|Contra (PlayChoice-10)|init_pcbboard||2,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,u4ct,1125418703,49152,8192,1,0,8192;maincpu,u1ct' +
      ',2680984020,0,65536,1,0,65536;maincpu,u2ct,1630197021,65536,65536,1,0,65536;key,security.prm,2327025530,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,1' +
      '92,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch' +
      '10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_goons|playch10|6|0|The Goonies (PlayChoice-10)|init_pccboard||87,64,63,0,0|bios,65536;maincpu,32768;chr,16384;key,16;menu,24576;prom,768;palette,192|bios,gn-u3,867036626,49152,8192,1,0,81' +
      '92;maincpu,gn-u1,4025158708,0,32768,1,0,32768;chr,gn-u2,261914441,0,16384,1,0,16384;key,security.prm,3453365512,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,122253' +
      '4620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;pro' +
      'm,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_mtoid|playch10|6|0|Metroid (PlayChoice-10)|init_pcdboard||1,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,mt-u5,1036144713,49152,8192,1,0,8192;maincpu,mt' +
      '-u1,1074200336,0,65536,1,0,65536;maincpu,mt-u2,2900802520,65536,65536,1,0,65536;key,security.prm,4020982985,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620' +
      ',0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,pl' +
      'aych10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_radrc|playch10|6|0|Rad Racer (PlayChoice-10)|init_pcdboard||1,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,rc-u5,2925591816,49152,8192,1,0,8192;maincpu,' +
      'rc-u1,3705891239,0,65536,1,0,65536;maincpu,rc-u2,949647797,65536,65536,1,0,65536;key,security.prm,399016185,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620' +
      ',0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,pl' +
      'aych10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_miket|playch10|6|0|Mike Tyson''s Punch-Out!! (PlayChoice-10)|init_pceboard||9,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,u5pt,3023365479,491' +
      '52,8192,1,0,8192;maincpu,u1pt,3755582190,0,131072,1,0,131072;chr,u3pt,1460357354,0,131072,1,0,131072;key,security.prm,1626860061,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palett' +
      'e,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,' +
      '0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_rcpam|playch10|6|0|R.C. Pro-Am (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,32768;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,pm-u2,898379239,49152,8192,1,0,81' +
      '92;maincpu,pm-u4,2194660901,0,32768,1,0,32768;chr,pm-u1,2210991431,0,32768,1,0,32768;chr,pm-u1,2210991431,32768,32768,1,0,32768;chr,pm-u1,2210991431,65536,32768,1,0,32768;chr,pm-u1,221099143' +
      '1,98304,32768,1,0,32768;key,security.prm,3609034885,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;' +
      'menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,30329544' +
      '4,512,256,1,0,256',
    'pc_ddrgn|playch10|6|0|Double Dragon (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,wd-u2,3754562936,49152,8192,1,' +
      '0,8192;maincpu,wd-u4,97091428,0,131072,1,0,131072;chr,wd-u1,1589514192,0,131072,1,0,131072;key,security.prm,4185103714,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10' +
      ',1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,' +
      '256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ngaid|playch10|6|0|Ninja Gaiden (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,u2ng,1963318934,49152,8192,1,0,' +
      '8192;maincpu,u4ng,1595833113,0,131072,1,0,131072;chr,u1ng,3972869579,0,131072,1,0,131072;key,security.prm,3965075926,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1' +
      '222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,25' +
      '6;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_tmnt|playch10|6|0|Teenage Mutant Ninja Turtles (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,u2u2,3184416960,' +
      '49152,8192,1,0,8192;maincpu,u4u2,214771925,0,131072,1,0,131072;chr,u1u2,2448432979,0,131072,1,0,131072;key,security.prm,4121136792,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;pale' +
      'tte,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,384626192' +
      '3,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ftqst|playch10|6|0|Uncle Fester''s Quest: The Addams Family (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,eq-u' +
      '2,2234671168,49152,8192,1,0,8192;maincpu,eq-u4,2503622319,0,131072,1,0,131072;chr,eq-u1,211909301,0,131072,1,0,131072;key,security.prm,476060887,0,16,1,0,16;bios,playch10,3576668282,0,16384,' +
      '1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,play' +
      'ch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_bstar|playch10|6|0|Baseball Stars: Be a Champ! (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,b9-u2,1777597820' +
      ',49152,8192,1,0,8192;maincpu,b9-u4,3490128666,0,131072,1,0,131072;chr,b9-u1,3457456228,0,131072,1,0,131072;key,security.prm,1049039696,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;' +
      'palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,38462' +
      '61923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_tbowl|playch10|6|0|Tecmo Bowl (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,tw-u2,371893011,49152,8192,1,0,81' +
      '92;maincpu,tw-u4,1326213566,0,131072,1,0,131072;chr,tw-u1,1152415983,0,131072,1,0,131072;key,security.prm,414372307,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,12' +
      '22534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256' +
      ';prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_virus|pc_drmro|6|0|Virus (Dr. Mario prototype, PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,32768;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,u2,3530968465,4915' +
      '2,8192,1,0,8192;maincpu,virus 3-12-90.u4,2770573943,0,32768,1,0,32768;chr,virus 3-12-90.u1,3526607534,0,32768,1,0,32768;chr,virus 3-12-90.u1,3526607534,32768,32768,1,0,32768;chr,virus 3-12-9' +
      '0.u1,3526607534,65536,32768,1,0,32768;chr,virus 3-12-90.u1,3526607534,98304,32768,1,0,32768;key,security.u6,3063089579,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10' +
      ',1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,' +
      '256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_rrngr|playch10|6|0|Chip''n Dale: Rescue Rangers (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,ru-u2,709622859,' +
      '49152,8192,1,0,8192;maincpu,ru-u4,43193637,0,131072,1,0,131072;chr,ru-u1,562905636,0,131072,1,0,131072;key,security.prm,472782949,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palet' +
      'te,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923' +
      ',0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_drmro|playch10|6|0|Dr. Mario (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,32768;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,vu-u2,1266182572,49152,8192,1,0,819' +
      '2;maincpu,vu-u4,3405949232,0,32768,1,0,32768;chr,vu-u1,105728691,0,32768,1,0,32768;chr,vu-u1,105728691,32768,32768,1,0,32768;chr,vu-u1,105728691,65536,32768,1,0,32768;chr,vu-u1,105728691,983' +
      '04,32768,1,0,32768;key,security.prm,455533964,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,p' +
      'laych10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,' +
      '256,1,0,256',
    'pc_bload|playch10|6|0|Bases Loaded (Prototype, PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,262144;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,new game 1.u2,113296' +
      '0965,49152,8192,1,0,8192;maincpu,u3,346520161,0,131072,1,0,131072;maincpu,bases loaded 9a70 prg-h.u4,4049140033,131072,131072,1,0,131072;chr,u1,50293481,0,131072,1,0,131072;key,security.u6,3' +
      '063089579,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,819' +
      '2;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ynoid|playch10|6|0|Yo! Noid (PlayChoice-10)|init_pcfboard||1,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,yc-u2,71925852,49152,8192,1,0,8192;' +
      'maincpu,yc-u4,1258286823,0,131072,1,0,131072;chr,yc-u1,2257548099,0,131072,1,0,131072;key,security.prm,2352440421,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222' +
      '534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;p' +
      'rom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_smb2|playch10|6|0|Super Mario Bros. 2 (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,mw-u3,3199120442,49152,81' +
      '92,1,0,8192;maincpu,mw-u5,126176063,0,131072,1,0,131072;chr,mw-u1,4072280432,0,131072,1,0,131072;key,security.prm,925847172,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,pla' +
      'ych10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256' +
      ',1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_smb3|playch10|6|0|Super Mario Bros. 3 (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,262144;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,u3um,1172909951,49152,819' +
      '2,1,0,8192;maincpu,u4um,1493912956,0,131072,1,0,131072;maincpu,u5um,3168949285,131072,131072,1,0,131072;chr,u1um,3264384073,0,131072,1,0,131072;key,security.prm,3834595653,0,16,1,0,16;bios,p' +
      'laych10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16' +
      '384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_mman3|playch10|6|0|Mega Man III (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,262144;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,xu-u3,3281538569,49152,8192,1,0' +
      ',8192;maincpu,xu-u4,2560828988,0,131072,1,0,131072;maincpu,xu-u5,3546637434,131072,131072,1,0,131072;chr,xu-u1,1076400494,0,131072,1,0,131072;key,security.prm,266791168,0,16,1,0,16;bios,play' +
      'ch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384' +
      ',8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_suprc|playch10|6|0|Super C (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,ue-u3,2735514184,49152,8192,1,0,8192' +
      ';maincpu,ue-u5,3355176131,0,131072,1,0,131072;chr,ue-u1,355636673,0,131072,1,0,131072;key,security.prm,3564570974,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222' +
      '534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;p' +
      'rom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_tmnt2|playch10|6|0|Teenage Mutant Ninja Turtles II: The Arcade Game (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,262144;chr,262144;key,16;menu,24576;prom,768;palette,192|' +
      'bios,2n-u3,1697219440,49152,8192,1,0,8192;maincpu,2n-u5,1904090182,0,262144,1,0,262144;chr,2n-u1,230446943,0,262144,1,0,262144;key,security.prm,595494169,0,16,1,0,16;bios,playch10,3576668282' +
      ',0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;' +
      'prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_wcup|playch10|6|0|Nintendo World Cup (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,xz-u3,3261903407,49152,819' +
      '2,1,0,8192;maincpu,xz-u5,827253397,0,131072,1,0,131072;chr,xz-u1,2454158675,0,131072,1,0,131072;key,security.prm,3783138678,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,pla' +
      'ych10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256' +
      ',1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ngai2|playch10|6|0|Ninja Gaiden Episode II: The Dark Sword of Chaos (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|' +
      'bios,nw-u3,3155659998,49152,8192,1,0,8192;maincpu,nw-u5,3292375266,0,131072,1,0,131072;chr,nw-u1,2383186864,0,131072,1,0,131072;key,security.prm,1747845073,0,16,1,0,16;bios,playch10,35766682' +
      '82,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,819' +
      '2;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ngai3|playch10|6|0|Ninja Gaiden Episode III: The Ancient Ship of Doom (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,19' +
      '2|bios,u33n,3350859609,49152,8192,1,0,8192;maincpu,u53n,4039605707,0,131072,1,0,131072;chr,u13n,1481363293,0,131072,1,0,131072;key,security.prm,326457667,0,16,1,0,16;bios,playch10,3576668282' +
      ',0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;' +
      'prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_pwbld|playch10|6|0|Power Blade (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,7t-u3,3989578182,49152,8192,1,0,' +
      '8192;maincpu,7t-u5,4205402033,0,131072,1,0,131072;chr,7t-u1,877388966,0,131072,1,0,131072;key,security.prm,832592456,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1' +
      '222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,25' +
      '6;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_rkats|playch10|6|0|Rockin'' Kats (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,7a-u3,892018236,49152,8192,1,0,' +
      '8192;maincpu,7a-u5,832360396,0,131072,1,0,131072;chr,7a-u1,1215996992,0,131072,1,0,131072;key,security.prm,1454070777,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,' +
      '1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,2' +
      '56;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_ttoon|playch10|6|0|Tiny Toon Adventures (prototype) (PlayChoice-10)|init_pcgboard||4,64,63,0,0|bios,65536;maincpu,131072;chr,131072;key,16;menu,24576;prom,768;palette,192|bios,tt-gm2.u3,3' +
      '530968465,49152,8192,1,0,8192;maincpu,tt-prg.u5,2629131158,0,131072,1,0,131072;chr,tt-chr.u1,2686758420,0,131072,1,0,131072;key,security.u6,3063089579,0,16,1,0,16;bios,playch10,3576668282,0,' +
      '16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;pro' +
      'm,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_radr2|playch10|6|0|Rad Racer II (PlayChoice-10)|init_pcgboard_type2||4,64,63,0,0|bios,65536;maincpu,65536;chr,65536;key,16;menu,24576;prom,768;palette,192|bios,qr-u3,210758243,49152,8192,' +
      '1,0,8192;maincpu,qr-u5,2878399383,0,65536,1,0,65536;chr,qr-u1,132077016,0,65536,1,0,65536;key,security.prm,1086648980,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,' +
      '1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,2' +
      '56;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_gntlt|playch10|6|0|Gauntlet (PlayChoice-10)|init_pcgboard_type2||4,64,63,0,0|bios,65536;maincpu,131072;chr,65536;key,16;menu,24576;prom,768;palette,192|bios,u3gl,1465342866,49152,8192,1,0' +
      ',8192;maincpu,nes-gl-0 prg,2202868004,0,131072,1,0,131072;chr,nes-gl-0 chr,651696546,0,65536,1,0,65536;key,security.prm,3128897043,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;pale' +
      'tte,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,384626192' +
      '3,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_pinbt|playch10|6|0|PinBot (PlayChoice-10)|init_pchboard||119,64,63,0,0|bios,65536;maincpu,131072;chr,65536;key,16;menu,24576;prom,768;palette,192|bios,io-u3,364546606,49152,8192,1,0,8192;' +
      'maincpu,io-u5,2675292219,0,131072,1,0,131072;chr,io-u1,2424962084,0,65536,1,0,65536;key,security.prm,2893411107,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,122253' +
      '4620,0,192,1,0,192;menu,playch10,2597321520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;pro' +
      'm,playch10,2724355182,256,256,1,0,256;prom,playch10,303295444,512,256,1,0,256',
    'pc_cshwk|playch10|6|0|Captain Sky Hawk (PlayChoice-10)|init_pciboard||7,64,63,0,0|bios,65536;maincpu,131072;key,16;menu,24576;prom,768;palette,192|bios,yw-u3,2644017673,49152,8192,1,0,8192;m' +
      'aincpu,yw-u1,2782929034,0,131072,1,0,131072;key,security.prm,3944511823,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321' +
      '520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;pr' +
      'om,playch10,303295444,512,256,1,0,256',
    'pc_sjetm|playch10|6|0|Solar Jetman (PlayChoice-10)|init_pciboard||7,64,63,0,0|bios,65536;maincpu,262144;key,16;menu,24576;prom,768;palette,192|bios,lj-u3,658345589,49152,8192,1,0,8192;maincp' +
      'u,lj-u1,2165422600,0,262144,1,0,262144;key,security.prm,4088295722,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321520,0' +
      ',8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;prom,pl' +
      'aych10,303295444,512,256,1,0,256',
    'pc_moglf|playch10|6|0|Mario''s Open Golf (PlayChoice-10)|init_pckboard||1,64,63,0,0|bios,65536;maincpu,262144;key,16;menu,24576;prom,768;palette,192|bios,ug-u2,3912433195,49152,8192,1,0,8192;' +
      'maincpu,ug-u4,152726092,0,262144,1,0,262144;key,security.prm,1664575189,0,16,1,0,16;bios,playch10,3576668282,0,16384,1,0,16384;palette,playch10,1222534620,0,192,1,0,192;menu,playch10,2597321' +
      '520,0,8192,1,0,8192;menu,playch10,3240308462,8192,8192,1,0,8192;menu,playch10,817978915,16384,8192,1,0,8192;prom,playch10,3846261923,0,256,1,0,256;prom,playch10,2724355182,256,256,1,0,256;pr' +
      'om,playch10,303295444,512,256,1,0,256',
    'starjack||7|270|Star Jacker (Sega)|starjack||1572864,255,246,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5320b.129,2058825421,0,8192,1,0,8192;maincpu,epr-5' +
      '321a.130,951685200,8192,8192,1,0,8192;maincpu,epr-5322a.131,272259419,16384,8192,1,0,8192;maincpu,epr-5323.132,1185877336,24576,8192,1,0,8192;maincpu,epr-5324.133,512356322,32768,8192,1,0,81' +
      '92;maincpu,epr-5325.134,3605232033,40960,8192,1,0,8192;sound,epr-5332.3,2054335293,0,8192,1,0,8192;tiles,epr-5331.82,622692751,0,8192,1,0,8192;tiles,epr-5330.65,3942942533,8192,8192,1,0,8192' +
      ';tiles,epr-5329.81,1049348845,16384,8192,1,0,8192;tiles,epr-5328.64,2664924319,24576,8192,1,0,8192;tiles,epr-5327.80,2045324465,32768,8192,1,0,8192;tiles,epr-5326.63,3128830791,40960,8192,1,' +
      '0,8192;sprites,epr-5318.86,1865293779,0,16384,1,0,16384;sprites,epr-5319.93,3958262169,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'starjacks|starjack|7|270|Star Jacker (Stern Electronics)|starjack||1572864,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,star_jacker_a1_ic29.129,15037998' +
      '39,0,8192,1,0,8192;maincpu,star_jacker_a1_ic30.130,2135267292,8192,8192,1,0,8192;maincpu,star_jacker_a1_ic31.131,1618264134,16384,8192,1,0,8192;maincpu,star_jacker_a1_ic32.132,474522618,2457' +
      '6,8192,1,0,8192;maincpu,star_jacker_a1_ic33.133,1972944209,32768,8192,1,0,8192;maincpu,star_jacker_a1_ic34.134,4134512132,40960,8192,1,0,8192;sound,star_jacker_a1_ic3.3,2054335293,0,8192,1,0' +
      ',8192;tiles,star_jacker_a1_ic82.82,622692751,0,8192,1,0,8192;tiles,star_jacker_a1_ic65.65,179407164,8192,8192,1,0,8192;tiles,epr-5456.81,1049348845,16384,8192,1,0,8192;tiles,epr-5455.64,2137' +
      '164518,24576,8192,1,0,8192;tiles,epr-5454.80,2045324465,32768,8192,1,0,8192;tiles,epr-5453.63,1540039998,40960,8192,1,0,8192;sprites,star_jacker_a1_ic86.86,1865293779,0,16384,1,0,16384;sprit' +
      'es,epr-5446.93,127431236,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'upndown||7|270|Up''n Down (315-5030)|upndown||5098,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr5516a.129,59540186,0,8192,1,0,8192;maincpu,epr5517a.13' +
      '0,1764811230,8192,8192,1,0,8192;maincpu,epr-5518.131,708250777,16384,8192,1,0,8192;maincpu,epr-5519.132,2640726616,24576,8192,1,0,8192;maincpu,epr-5520.133,546175967,32768,8192,1,0,8192;main' +
      'cpu,epr-5521.134,3887650938,40960,8192,1,0,8192;sound,epr-5535.3,3478015045,0,8192,1,0,8192;tiles,epr-5527.82,3000375025,0,8192,1,0,8192;tiles,epr-5526.65,2324378562,8192,8192,1,0,8192;tiles' +
      ',epr-5525.81,3880371695,16384,8192,1,0,8192;tiles,epr-5524.64,2340972882,24576,8192,1,0,8192;tiles,epr-5523.80,3739104729,32768,8192,1,0,8192;tiles,epr-5522.63,1584242175,40960,8192,1,0,8192' +
      ';sprites,epr-5514.86,4240484491,0,16384,1,0,16384;sprites,epr-5515.93,1620084792,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'upndownu|upndown|7|270|Up''n Down (not encrypted)|sys1ppi||0,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5679.129,3304257986,0,8192,1,0,8192;maincpu' +
      ',epr-5680.130,2206138908,8192,8192,1,0,8192;maincpu,epr-5681.131,3787980670,16384,8192,1,0,8192;maincpu,epr-5682.132,1247730718,24576,8192,1,0,8192;maincpu,epr-5520.133,546175967,32768,8192,' +
      '1,0,8192;maincpu,epr-5684.133,855283162,40960,8192,1,0,8192;sound,epr-5528.3,13452459,0,8192,1,0,8192;tiles,epr-5527.82,3000375025,0,8192,1,0,8192;tiles,epr-5526.65,2324378562,8192,8192,1,0,' +
      '8192;tiles,epr-5525.81,3880371695,16384,8192,1,0,8192;tiles,epr-5524.64,2340972882,24576,8192,1,0,8192;tiles,epr-5523.80,3739104729,32768,8192,1,0,8192;tiles,epr-5522.63,1584242175,40960,819' +
      '2,1,0,8192;sprites,epr-5514.86,4240484491,0,16384,1,0,16384;sprites,epr-5515.93,1620084792,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'regulus||7|270|Regulus (315-5033, Rev A.)|regulus||5033,255,126,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5640a.129,3673888040,0,8192,1,0,8192;maincpu,ep' +
      'r-5641a.130,265061646,8192,8192,1,0,8192;maincpu,epr-5642a.131,1341127191,16384,8192,1,0,8192;maincpu,epr-5643a.132,3098312372,24576,8192,1,0,8192;maincpu,epr-5644.133,4291844989,32768,8192,' +
      '1,0,8192;maincpu,epr-5645a.134,1800140668,40960,8192,1,0,8192;sound,epr-5652.3,1961741208,0,8192,1,0,8192;tiles,epr-5651.82,4034870914,0,8192,1,0,8192;tiles,epr-5650.65,2227288738,8192,8192,' +
      '1,0,8192;tiles,epr-5649.81,1735706773,16384,8192,1,0,8192;tiles,epr-5648.64,208267562,24576,8192,1,0,8192;tiles,epr-5647.80,2469459893,32768,8192,1,0,8192;tiles,epr-5646.63,1308281788,40960,' +
      '8192,1,0,8192;sprites,epr-5638.86,1634952157,0,16384,1,0,16384;sprites,epr-5639.93,2766950705,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'reguluso|regulus|7|270|Regulus (315-5033)|regulus||5033,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5640.129,2200228052,0,8192,1,0,8192;maincpu,epr' +
      '-5641.130,168424903,8192,8192,1,0,8192;maincpu,epr-5642.131,4280791798,16384,8192,1,0,8192;maincpu,epr-5643.132,226917872,24576,8192,1,0,8192;maincpu,epr-5644.133,4291844989,32768,8192,1,0,8' +
      '192;maincpu,epr-5645.134,1470280884,40960,8192,1,0,8192;sound,epr-5652.3,1961741208,0,8192,1,0,8192;tiles,epr-5651.82,4034870914,0,8192,1,0,8192;tiles,epr-5650.65,2227288738,8192,8192,1,0,81' +
      '92;tiles,epr-5649.81,1735706773,16384,8192,1,0,8192;tiles,epr-5648.64,208267562,24576,8192,1,0,8192;tiles,epr-5647.80,2469459893,32768,8192,1,0,8192;tiles,epr-5646.63,1308281788,40960,8192,1' +
      ',0,8192;sprites,epr-5638.86,1634952157,0,16384,1,0,16384;sprites,epr-5639.93,2766950705,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'regulusu|regulus|7|270|Regulus (not encrypted)|sys1ppi||0,255,126,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5950.129,990149479,0,8192,1,0,8192;maincpu,ep' +
      'r-5951.130,3596899243,8192,8192,1,0,8192;maincpu,epr-5952.131,4090500490,16384,8192,1,0,8192;maincpu,epr-5953.132,2846707524,24576,8192,1,0,8192;maincpu,epr-5644.133,4291844989,32768,8192,1,' +
      '0,8192;maincpu,epr-5955.134,1709028003,40960,8192,1,0,8192;sound,epr-5652.3,1961741208,0,8192,1,0,8192;tiles,epr-5651.82,4034870914,0,8192,1,0,8192;tiles,epr-5650.65,2227288738,8192,8192,1,0' +
      ',8192;tiles,epr-5649.81,1735706773,16384,8192,1,0,8192;tiles,epr-5648.64,208267562,24576,8192,1,0,8192;tiles,epr-5647.80,2469459893,32768,8192,1,0,8192;tiles,epr-5646.63,1308281788,40960,819' +
      '2,1,0,8192;sprites,epr-5638.86,1634952157,0,16384,1,0,16384;sprites,epr-5639.93,2766950705,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'mrviking||7|270|Mister Viking (315-5041)|mrviking||1053617,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5873.129,349312548,0,8192,1,0,8192;maincpu,e' +
      'pr-5874.130,1844960903,8192,8192,1,0,8192;maincpu,epr-5875.131,2887934208,16384,8192,1,0,8192;maincpu,epr-5876.132,3883774428,24576,8192,1,0,8192;maincpu,epr-5755.133,3990235873,32768,8192,1' +
      ',0,8192;maincpu,epr-5756.134,295125056,40960,8192,1,0,8192;sound,epr-5763.3,3608291341,0,8192,1,0,8192;tiles,epr-5762.82,1251070090,0,8192,1,0,8192;tiles,epr-5761.65,4158004069,8192,8192,1,0' +
      ',8192;tiles,epr-5760.81,2500089888,16384,8192,1,0,8192;tiles,epr-5759.64,1604038222,24576,8192,1,0,8192;tiles,epr-5758.80,2156848902,32768,8192,1,0,8192;tiles,epr-5757.63,1208971380,40960,81' +
      '92,1,0,8192;sprites,epr-5749.86,3796271821,0,16384,1,0,16384;sprites,epr-5750.93,1701106093,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'mrvikingj|mrviking|7|270|Mister Viking (315-5041, Japan)|mrviking||1053617,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5751.129,2929173701,0,8192,1' +
      ',0,8192;maincpu,epr-5752.130,3566102310,8192,8192,1,0,8192;maincpu,epr-5753.131,684066951,16384,8192,1,0,8192;maincpu,epr-5754.132,524807426,24576,8192,1,0,8192;maincpu,epr-5755.133,39902358' +
      '73,32768,8192,1,0,8192;maincpu,epr-5756.134,295125056,40960,8192,1,0,8192;sound,epr-5763.3,3608291341,0,8192,1,0,8192;tiles,epr-5762.82,1251070090,0,8192,1,0,8192;tiles,epr-5761.65,415800406' +
      '9,8192,8192,1,0,8192;tiles,epr-5760.81,2500089888,16384,8192,1,0,8192;tiles,epr-5759.64,1604038222,24576,8192,1,0,8192;tiles,epr-5758.80,2156848902,32768,8192,1,0,8192;tiles,epr-5757.63,1208' +
      '971380,40960,8192,1,0,8192;sprites,epr-5749.86,3796271821,0,16384,1,0,16384;sprites,epr-5750.93,1701106093,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'swat||7|270|SWAT (315-5048)|swat||5048,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr5807b.129,2480643231,0,8192,1,0,8192;maincpu,epr-5808.130,1729193' +
      '573,8192,8192,1,0,8192;maincpu,epr-5809.131,4252577737,16384,8192,1,0,8192;maincpu,epr-5810.132,3693815709,24576,8192,1,0,8192;maincpu,epr-5811.133,155073201,32768,8192,1,0,8192;maincpu,epr-' +
      '5812.134,1543334191,40960,8192,1,0,8192;sound,epr-5819.3,4138717437,0,8192,1,0,8192;tiles,epr-5818.82,2988454873,0,8192,1,0,8192;tiles,epr-5817.65,4254345111,8192,8192,1,0,8192;tiles,epr-581' +
      '6.81,1132738413,16384,8192,1,0,8192;tiles,epr-5815.64,380437612,24576,8192,1,0,8192;tiles,epr-5814.80,3195149465,32768,8192,1,0,8192;tiles,epr-5813.63,222478974,40960,8192,1,0,8192;sprites,e' +
      'pr-5805.86,1517496421,0,16384,1,0,16384;sprites,epr-5806.93,648816012,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'flickyo|flicky|7|0|Flicky (64k Version, 315-5051, set 1)|flickyo||5051,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5857.ic129,2790967438,0,8192,1,0' +
      ',8192;maincpu,epr-5858a.ic30,414454516,8192,8192,1,0,8192;maincpu,epr-5859.ic31,2773847422,16384,8192,1,0,8192;maincpu,epr-5860.ic32,456523505,24576,8192,1,0,8192;sound,epr-5869.120,18309481' +
      '74,0,8192,1,0,8192;tiles,epr-5868.62,1946297707,0,8192,1,0,8192;tiles,epr-5867.61,794618160,8192,8192,1,0,8192;tiles,epr-5866.64,2524913050,16384,8192,1,0,8192;tiles,epr-5865.63,64594764,245' +
      '76,8192,1,0,8192;tiles,epr-5864.66,3864654680,32768,8192,1,0,8192;tiles,epr-5863.65,2761345557,40960,8192,1,0,8192;sprites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,6445' +
      '44399,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'flickys1|flicky|7|0|Flicky (64k Version, 315-5051, set 2)|flickyo||5051,255,248,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,ic129,1880172380,0,8192,1,0,8192;ma' +
      'incpu,ic130,3891069229,8192,8192,1,0,8192;maincpu,ic131,3320417489,16384,8192,1,0,8192;maincpu,ic132,240198338,24576,8192,1,0,8192;sound,epr-5869.120,1830948174,0,8192,1,0,8192;tiles,epr-586' +
      '8.62,1946297707,0,8192,1,0,8192;tiles,epr-5867.61,794618160,8192,8192,1,0,8192;tiles,epr-5866.64,2524913050,16384,8192,1,0,8192;tiles,epr-5865.63,64594764,24576,8192,1,0,8192;tiles,epr-5864.' +
      '66,3864654680,32768,8192,1,0,8192;tiles,epr-5863.65,2761345557,40960,8192,1,0,8192;sprites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,644544399,16384,16384,1,0,16384;look' +
      'up,pr-5317.76,1686327480,0,256,1,0,256',
    'flickyup|flicky|7|0|Flicky (64k Version, on Up''n Down boardset, set 1)|flickyo||5051,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,2764-ic29,1505374471,0' +
      ',8192,1,0,8192;maincpu,2764-ic30,1552163183,8192,8192,1,0,8192;maincpu,2764-ic31,274805498,16384,8192,1,0,8192;maincpu,2764-ic32,3320479576,24576,8192,1,0,8192;sound,epr-5869.120,1830948174,' +
      '0,8192,1,0,8192;tiles,epr-5868.62,1946297707,0,8192,1,0,8192;tiles,epr-5867.61,794618160,8192,8192,1,0,8192;tiles,epr-5866.64,2524913050,16384,8192,1,0,8192;tiles,epr-5865.63,64594764,24576,' +
      '8192,1,0,8192;tiles,epr-5864.66,3864654680,32768,8192,1,0,8192;tiles,epr-5863.65,2761345557,40960,8192,1,0,8192;sprites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,6445443' +
      '99,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'flickyupa|flicky|7|0|Flicky (64k Version, on Up''n Down boardset, set 2)|flickyo||5051,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,1,1161369672,0,8192,1' +
      ',0,8192;maincpu,2,3205876610,8192,8192,1,0,8192;maincpu,3,1860439540,16384,8192,1,0,8192;maincpu,4,4260151989,24576,8192,1,0,8192;sound,13.120,1830948174,0,8192,1,0,8192;tiles,7.62,194629770' +
      '7,0,8192,1,0,8192;tiles,10.61,794618160,8192,8192,1,0,8192;tiles,6.64,2524913050,16384,8192,1,0,8192;tiles,9.63,64594764,24576,8192,1,0,8192;tiles,5.66,3864654680,32768,8192,1,0,8192;tiles,8' +
      '.65,2761345557,40960,8192,1,0,8192;sprites,12.117,3052967073,0,16384,1,0,16384;sprites,11.110,644544399,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wmatch||7|270|Water Match (315-5064)|wmatch||1053640,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,wm.129,3067823170,0,8192,1,0,8192;maincpu,wm.130,15037' +
      '00896,8192,8192,1,0,8192;maincpu,wm.131,1286833514,16384,8192,1,0,8192;maincpu,wm.132,3806612265,24576,8192,1,0,8192;maincpu,wm.133,1134781509,32768,8192,1,0,8192;maincpu,wm.134,1445230924,4' +
      '0960,8192,1,0,8192;sound,wm.3,1355984823,0,8192,1,0,8192;tiles,wm.82,1410272243,0,8192,1,0,8192;tiles,wm.65,2462180254,8192,8192,1,0,8192;tiles,wm.81,1778515754,16384,8192,1,0,8192;tiles,wm.' +
      '64,2867217563,24576,8192,1,0,8192;tiles,wm.80,4231990228,32768,8192,1,0,8192;tiles,wm.63,3268320147,40960,8192,1,0,8192;sprites,wm.86,596304101,0,16384,1,0,16384;sprites,wm.93,2733740400,163' +
      '84,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'bullfgt||7|0|Bullfight (315-5065)|bullfgt||5065,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-.129,703697238,0,8192,1,0,8192;maincpu,epr-.130,3816631' +
      '189,8192,8192,1,0,8192;maincpu,epr-.131,3941955389,16384,8192,1,0,8192;maincpu,epr-.132,1925433106,24576,8192,1,0,8192;maincpu,epr-.133,2107614413,32768,8192,1,0,8192;maincpu,epr-.134,102705' +
      '047,40960,8192,1,0,8192;sound,epr-6077.120,44267010,0,8192,1,0,8192;tiles,epr-.82,3072079007,0,8192,1,0,8192;tiles,epr-.65,2262740904,8192,8192,1,0,8192;tiles,epr-6087.81,645362732,16384,819' +
      '2,1,0,8192;tiles,epr-.64,1862951614,24576,8192,1,0,8192;tiles,epr-6085.80,2621299810,32768,8192,1,0,8192;tiles,epr-.63,3237799292,40960,8192,1,0,8192;sprites,epr-6069.86,4268301889,0,16384,1' +
      ',0,16384;sprites,epr-6070.93,888176863,16384,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'nprinces|seganinj|7|0|Ninja Princess (Japan, 315-5051, 64k Ver. bootleg?)|flickyo||5051,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6612.129,456169' +
      '327,0,8192,1,0,8192;maincpu,epr-6613.130,405282599,8192,8192,1,0,8192;maincpu,epr-6614.131,1778138483,16384,8192,1,0,8192;maincpu,epr-6615.132,486765768,24576,8192,1,0,8192;maincpu,epr-6616.' +
      '133,1935764995,32768,8192,1,0,8192;maincpu,epr-6617.134,548862101,40960,8192,1,0,8192;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,721021675,0,8192,1,0,8192;tiles,epr-6557' +
      '.61,1857106384,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6555.63,2137430700,24576,8192,1,0,8192;tiles,epr-6554.66,1523175941,32768,8192,1,0,8192;tiles,epr' +
      '-6553.65,3951208702,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,epr-6547.110,876944136,32768,16384,1,0,' +
      '16384;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'nprincesu|seganinj|7|0|Ninja Princess (Japan, 64k Ver. not encrypted)|sys1ppi||0,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6573.129,3532758141,0,' +
      '8192,1,0,8192;maincpu,epr-6574.130,1511204915,8192,8192,1,0,8192;maincpu,epr-6575.131,2840267732,16384,8192,1,0,8192;maincpu,epr-6576.132,668187611,24576,8192,1,0,8192;maincpu,epr-6577.133,1' +
      '935764995,32768,8192,1,0,8192;maincpu,epr-6578.134,2875738527,40960,8192,1,0,8192;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,721021675,0,8192,1,0,8192;tiles,epr-6557.61,' +
      '1857106384,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6555.63,2137430700,24576,8192,1,0,8192;tiles,epr-6554.66,1523175941,32768,8192,1,0,8192;tiles,epr-655' +
      '3.65,3951208702,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,epr-6547.110,876944136,32768,16384,1,0,1638' +
      '4;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy2|wboy|7|0|Wonder Boy (set 2, 315-5178)|wboy2||5178,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7587.129,465269588,0,8192,1,0,8192;maincpu,epr-' +
      '7588.130,553677843,8192,8192,1,0,8192;maincpu,epr-7589.131,1152582707,16384,8192,1,0,8192;maincpu,epr-7590.132,3142736395,24576,8192,1,0,8192;maincpu,epr-7591.133,2205788707,32768,8192,1,0,8' +
      '192;maincpu,epr-7592.134,3345458647,40960,8192,1,0,8192;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,1868692977,8192,8192,1,0,8' +
      '192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.65,1626867377,40960,8192' +
      ',1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,1,0,16384;sprites,epr-7488.05,8138' +
      '523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy2u|wboy|7|0|Wonder Boy (set 2, not encrypted)|sys1ppi||0,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,ic129_02.bin,851752713,0,8192,1,0,8192;maincpu' +
      ',ic130_03.bin,1447444190,8192,8192,1,0,8192;maincpu,ic131_04.bin,2002703250,16384,8192,1,0,8192;maincpu,ic132_05.bin,2073175816,24576,8192,1,0,8192;maincpu,epr-7591.133,2205788707,32768,8192' +
      ',1,0,8192;maincpu,epr-7592.134,3345458647,40960,8192,1,0,8192;sound,epr7498a.3,3247972444,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,1868692977,8192,8192,1' +
      ',0,8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.65,1626867377,40960,' +
      '8192,1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,1,0,16384;sprites,epr-7488.05,' +
      '8138523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy6|wboy|7|0|Wonder Boy (set 6, 315-5179)|wboy6||5179,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7731.129,2541145782,0,8192,1,0,8192;maincpu,epr' +
      '-7732.130,1962871064,8192,8192,1,0,8192;maincpu,epr-7733.131,130593940,16384,8192,1,0,8192;maincpu,epr-7734.132,2394776716,24576,8192,1,0,8192;maincpu,epr-7735.133,2205788707,32768,8192,1,0,' +
      '8192;maincpu,epr-7736.134,3345458647,40960,8192,1,0,8192;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,1868692977,8192,8192,1,0,' +
      '8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.65,1626867377,40960,819' +
      '2,1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,1,0,16384;sprites,epr-7488.05,813' +
      '8523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wbdeluxe|wboy|7|0|Wonder Boy Deluxe|sys1ppi||0,255,108,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,wbd1.bin,2713639895,0,8192,1,0,8192;maincpu,ic130_03.bin,144' +
      '7444190,8192,8192,1,0,8192;maincpu,wbd3.bin,1875754316,16384,8192,1,0,8192;maincpu,ic132_05.bin,2073175816,24576,8192,1,0,8192;maincpu,wbd5.bin,4138739970,32768,8192,1,0,8192;maincpu,wbd6.bi' +
      'n,1138696702,40960,8192,1,0,8192;sound,epr7498a.3,3247972444,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,1868692977,8192,8192,1,0,8192;tiles,epr-7495.64,177' +
      '9248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.65,1626867377,40960,8192,1,0,8192;sprites,epr-748' +
      '5.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,1,0,16384;sprites,epr-7488.05,8138523,49152,16384,1,0,16384' +
      ';lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'raflesiau|raflesia|7|270|Rafflesia (not encrypted)|sys1ppi||0,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7433.129,1867067824,0,8192,1,0,8192;mainc' +
      'pu,epr-7434.130,3964068379,8192,8192,1,0,8192;maincpu,epr-7435.131,3761635179,16384,8192,1,0,8192;maincpu,epr-7436.132,1697098471,24576,8192,1,0,8192;maincpu,epr-7437.133,3778926052,32768,81' +
      '92,1,0,8192;maincpu,epr-7438.134,2695513897,40960,8192,1,0,8192;sound,epr-7420.120,339244646,0,8192,1,0,8192;tiles,epr-7419.82,3218469708,0,8192,1,0,8192;tiles,epr-7418.65,4174105014,8192,81' +
      '92,1,0,8192;tiles,epr-7417.81,3862233532,16384,8192,1,0,8192;tiles,epr-7416.64,155080339,24576,8192,1,0,8192;tiles,epr-7415.80,445475798,32768,8192,1,0,8192;tiles,epr-7414.63,1562440216,4096' +
      '0,8192,1,0,8192;sprites,epr-7407.3,4037001303,0,16384,1,0,16384;sprites,epr-7409.1,2174741944,16384,16384,1,0,16384;sprites,epr-7408.4,831124284,32768,16384,1,0,16384;sprites,epr-7410.2,3470' +
      '215049,49152,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'flicky||7|0|Flicky (128k Version, 315-5051)|flicky||5051,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5978a.116,695145618,0,16384,1,0,16384;maincpu,' +
      'epr-5979a.109,1689272057,16384,16384,1,0,16384;sound,epr-5869.120,1830948174,0,8192,1,0,8192;tiles,epr-5868.62,1946297707,0,8192,1,0,8192;tiles,epr-5867.61,794618160,8192,8192,1,0,8192;tiles' +
      ',epr-5866.64,2524913050,16384,8192,1,0,8192;tiles,epr-5865.63,64594764,24576,8192,1,0,8192;tiles,epr-5864.66,3864654680,32768,8192,1,0,8192;tiles,epr-5863.65,2761345557,40960,8192,1,0,8192;s' +
      'prites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,644544399,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'flickya|flicky|7|0|Flicky (128k Version, 315-5051, larger ROMs)|flicky||5051,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-5978a.116,695145618,0,1638' +
      '4,1,0,16384;maincpu,epr-5979a.109,1689272057,16384,16384,1,0,16384;sound,epr-5869.120,1830948174,0,8192,1,0,8192;tiles,epr-6001.62,4054274560,0,16384,1,0,16384;tiles,epr-6000.64,698019767,16' +
      '384,16384,1,0,16384;tiles,epr-5999.66,480588119,32768,16384,1,0,16384;sprites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,644544399,16384,16384,1,0,16384;lookup,pr-5317.76' +
      ',1686327480,0,256,1,0,256',
    'flickyb|flicky|7|0|Flicky (128k Version, 315-5051, larger ROMs, newer)|flicky||5051,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,e-2_0.116,3969187259,0,' +
      '16384,1,0,16384;maincpu,109,2853286804,16384,16384,1,0,16384;sound,epr-5869.120,1830948174,0,8192,1,0,8192;tiles,epr-6001.62,4054274560,0,16384,1,0,16384;tiles,epr-6000.64,698019767,16384,16' +
      '384,1,0,16384;tiles,epr-5999.66,480588119,32768,16384,1,0,16384;sprites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,644544399,16384,16384,1,0,16384;lookup,pr-5317.76,16863' +
      '27480,0,256,1,0,256',
    'flickys2|flicky|7|0|Flicky (128k Version, not encrypted)|sys1pio||0,255,250,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6621.bin,2988438854,0,16384,1,0,163' +
      '84;maincpu,epr-6622.bin,322604017,16384,16384,1,0,16384;sound,epr-5869.120,1830948174,0,8192,1,0,8192;tiles,epr-5868.62,1946297707,0,8192,1,0,8192;tiles,epr-5867.61,794618160,8192,8192,1,0,8' +
      '192;tiles,epr-5866.64,2524913050,16384,8192,1,0,8192;tiles,epr-5865.63,64594764,24576,8192,1,0,8192;tiles,epr-5864.66,3864654680,32768,8192,1,0,8192;tiles,epr-5863.65,2761345557,40960,8192,1' +
      ',0,8192;sprites,epr-5855.117,3052967073,0,16384,1,0,16384;sprites,epr-5856.110,644544399,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'thetogyu|bullfgt|7|0|The Togyu (315-5065, Japan)|thetogyu||5065,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6071.116,2528476665,0,16384,1,0,16384;m' +
      'aincpu,epr-6072.109,4156206544,16384,16384,1,0,16384;maincpu,epr-6073.96,1914368358,32768,16384,1,0,16384;sound,epr-6077.120,44267010,0,8192,1,0,8192;tiles,epr-6089.62,2709775871,0,8192,1,0,' +
      '8192;tiles,epr-6088.61,3105469606,8192,8192,1,0,8192;tiles,epr-6087.64,645362732,16384,8192,1,0,8192;tiles,epr-6086.63,1991614596,24576,8192,1,0,8192;tiles,epr-6085.66,2621299810,32768,8192,' +
      '1,0,8192;tiles,epr-6084.65,2430728799,40960,8192,1,0,8192;sprites,epr-6069.117,4268301889,0,16384,1,0,16384;sprites,epr-6070.110,888176863,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,' +
      '0,256,1,0,256',
    'spatter||7|0|Spatter (315-5096)|spatter||1053672,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6392.116,849036550,0,16384,1,0,16384;maincpu,epr-6393.' +
      '109,995549791,16384,16384,1,0,16384;maincpu,epr-6394.96,1685852929,32768,16384,1,0,16384;sound,epr-6316.120,502879505,0,8192,1,0,8192;tiles,epr-6328.62,2730436658,0,8192,1,0,8192;tiles,epr-6' +
      '397.61,3322758257,8192,8192,1,0,8192;tiles,epr-6326.64,648002380,16384,8192,1,0,8192;tiles,epr-6396.63,3244085051,24576,8192,1,0,8192;tiles,epr-6324.66,2327033187,32768,8192,1,0,8192;tiles,e' +
      'pr-6395.65,1057501285,40960,8192,1,0,8192;sprites,epr-6306.04,3899777330,0,16384,1,0,16384;sprites,epr-6308.117,2579683598,16384,16384,1,0,16384;sprites,epr-6307.05,173724995,32768,16384,1,0' +
      ',16384;sprites,epr-6309.110,1948495256,49152,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'spattera|spatter|7|0|Spatter (315-5099)|spattera||1053675,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6597.116,4220685213,0,16384,1,0,16384;maincpu' +
      ',epr-6598.109,1576993658,16384,16384,1,0,16384;maincpu,epr-6599.96,2074730075,32768,16384,1,0,16384;sound,epr-6316.120,502879505,0,8192,1,0,8192;tiles,epr-6328.62,2730436658,0,8192,1,0,8192;' +
      'tiles,epr-6397.61,3322758257,8192,8192,1,0,8192;tiles,epr-6326.64,648002380,16384,8192,1,0,8192;tiles,epr-6396.63,3244085051,24576,8192,1,0,8192;tiles,epr-6324.66,2327033187,32768,8192,1,0,8' +
      '192;tiles,epr-6395.65,1057501285,40960,8192,1,0,8192;sprites,epr-6306.04,3899777330,0,16384,1,0,16384;sprites,epr-6308.117,2579683598,16384,16384,1,0,16384;sprites,epr-6307.05,173724995,3276' +
      '8,16384,1,0,16384;sprites,epr-6309.110,1948495256,49152,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'ssanchan|spatter|7|0|Sanrin San Chan (Japan, 315-5096)|spatter||1053672,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6310.116,649344769,0,16384,1,0,' +
      '16384;maincpu,epr-6311.109,3408643616,16384,16384,1,0,16384;maincpu,epr-6312.96,1907448647,32768,16384,1,0,16384;sound,epr-6316.120,502879505,0,8192,1,0,8192;tiles,epr-6328.62,2730436658,0,8' +
      '192,1,0,8192;tiles,epr-6327.61,1395228937,8192,8192,1,0,8192;tiles,epr-6326.64,648002380,16384,8192,1,0,8192;tiles,epr-6325.63,3204679493,24576,8192,1,0,8192;tiles,epr-6324.66,2327033187,327' +
      '68,8192,1,0,8192;tiles,epr-6323.65,60057404,40960,8192,1,0,8192;sprites,epr-6306.04,3899777330,0,16384,1,0,16384;sprites,epr-6308.117,2579683598,16384,16384,1,0,16384;sprites,epr-6307.05,173' +
      '724995,32768,16384,1,0,16384;sprites,epr-6309.110,1948495256,49152,16384,1,0,16384;lookup,pr-5317.106,1686327480,0,256,1,0,256',
    'pitfall2||7|0|Pitfall II (315-5093)|pitfall2||5093,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6456a.116,3167240299,0,16384,1,0,16384;maincpu,epr-6' +
      '457a.109,2685861162,16384,16384,1,0,16384;maincpu,epr-6458a.96,1546695656,32768,16384,1,0,16384;sound,epr-6462.120,2260439429,0,8192,1,0,8192;tiles,epr-6474a.62,2669089209,0,8192,1,0,8192;ti' +
      'les,epr-6473a.61,2387851485,8192,8192,1,0,8192;tiles,epr-6472a.64,3774040593,16384,8192,1,0,8192;tiles,epr-6471a.63,3585900636,24576,8192,1,0,8192;tiles,epr-6470a.66,339309215,32768,8192,1,0' +
      ',8192;tiles,epr-6469a.65,3836504353,40960,8192,1,0,8192;sprites,epr-6454a.117,2782488448,0,16384,1,0,16384;sprites,epr-6455.05,854484129,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,' +
      '256,1,0,256',
    'pitfall2a|pitfall2|7|0|Pitfall II (315-5093, Flicky Conversion)|pitfall2||5093,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6505.116,3061225273,0,16' +
      '384,1,0,16384;maincpu,epr-6506.109,484880068,16384,16384,1,0,16384;maincpu,epr-6458a.96,1546695656,32768,16384,1,0,16384;sound,epr-6462.120,2260439429,0,8192,1,0,8192;tiles,epr-6474a.62,2669' +
      '089209,0,8192,1,0,8192;tiles,epr-6473a.61,2387851485,8192,8192,1,0,8192;tiles,epr-6472a.64,3774040593,16384,8192,1,0,8192;tiles,epr-6471a.63,3585900636,24576,8192,1,0,8192;tiles,epr-6470a.66' +
      ',339309215,32768,8192,1,0,8192;tiles,epr-6469a.65,3836504353,40960,8192,1,0,8192;sprites,epr-6454a.117,2782488448,0,16384,1,0,16384;sprites,epr-6455.05,854484129,16384,16384,1,0,16384;lookup' +
      ',pr-5317.76,1686327480,0,256,1,0,256',
    'pitfall2u|pitfall2|7|0|Pitfall II (not encrypted)|sys1pio||0,255,222,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6623.116,3165945558,0,16384,1,0,16384;main' +
      'cpu,epr-6624a.109,1854605761,16384,16384,1,0,16384;maincpu,epr-6625.96,3696526522,32768,16384,1,0,16384;sound,epr-6462.120,2260439429,0,8192,1,0,8192;tiles,epr-6474a.62,2669089209,0,8192,1,0' +
      ',8192;tiles,epr-6473a.61,2387851485,8192,8192,1,0,8192;tiles,epr-6472a.64,3774040593,16384,8192,1,0,8192;tiles,epr-6471a.63,3585900636,24576,8192,1,0,8192;tiles,epr-6470a.66,339309215,32768,' +
      '8192,1,0,8192;tiles,epr-6469a.65,3836504353,40960,8192,1,0,8192;sprites,epr-6454a.117,2782488448,0,16384,1,0,16384;sprites,epr-6455.05,854484129,16384,16384,1,0,16384;lookup,pr-5317.76,16863' +
      '27480,0,256,1,0,256',
    'seganinj||7|0|Sega Ninja (315-5102)|seganinj||5102,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6594a.116,2781923792,0,16384,1,0,16384;maincpu,epr-6' +
      '595a.109,3118888796,16384,16384,1,0,16384;maincpu,epr-6596a.96,4075729112,32768,16384,1,0,16384;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,721021675,0,8192,1,0,8192;tile' +
      's,epr-6592.61,2013584262,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6590.63,3213200557,24576,8192,1,0,8192;tiles,epr-6554.66,1523175941,32768,8192,1,0,8192' +
      ';tiles,epr-6588.65,3700628923,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,epr-6547.110,876944136,32768,' +
      '16384,1,0,16384;sprites,epr-6549a.05,2085701772,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'seganinju|seganinj|7|0|Sega Ninja (not encrypted)|sys1pio||0,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7149.116,3449794023,0,16384,1,0,16384;main' +
      'cpu,epr-7150.109,3278066146,16384,16384,1,0,16384;maincpu,epr-7151.96,4075729112,32768,16384,1,0,16384;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,721021675,0,8192,1,0,81' +
      '92;tiles,epr-6592.61,2013584262,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6590.63,3213200557,24576,8192,1,0,8192;tiles,epr-6554.66,1523175941,32768,8192,1' +
      ',0,8192;tiles,epr-6588.65,3700628923,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,epr-6547.110,876944136' +
      ',32768,16384,1,0,16384;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'seganinja|seganinj|7|0|Sega Ninja (315-5113)|seganinja||5133,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6879.116,3404195103,0,16384,1,0,16384;main' +
      'cpu,epr-6880.109,2063097345,16384,16384,1,0,16384;maincpu,epr-6881.96,4075729112,32768,16384,1,0,16384;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,721021675,0,8192,1,0,81' +
      '92;tiles,epr-6592.61,2013584262,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6590.63,3213200557,24576,8192,1,0,8192;tiles,epr-6554.66,1523175941,32768,8192,1' +
      ',0,8192;tiles,epr-6588.65,3700628923,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,epr-6547.110,876944136' +
      ',32768,16384,1,0,16384;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'ninja|seganinj|7|0|Ninja (315-5102)|seganinj||5102,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6594.116,1055974908,0,16384,1,0,16384;maincpu,epr-65' +
      '95.109,2976846797,16384,16384,1,0,16384;maincpu,epr-6552.96,4075729112,32768,16384,1,0,16384;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,721021675,0,8192,1,0,8192;tiles,e' +
      'pr-6592.61,2295383969,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6590.63,2507029345,24576,8192,1,0,8192;tiles,epr-6554.66,1523175941,32768,8192,1,0,8192;ti' +
      'les,epr-6588.65,37360803,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,epr-6547.110,876944136,32768,16384' +
      ',1,0,16384;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'nprinceso|seganinj|7|0|Ninja Princess (Japan, 315-5098, 128k Ver.)|nprinceso||5098,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6550.116,1601001969,' +
      '0,16384,1,0,16384;maincpu,epr-6551.109,452015026,16384,16384,1,0,16384;maincpu,epr-6552.96,4075729112,32768,16384,1,0,16384;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-6558.62,72' +
      '1021675,0,8192,1,0,8192;tiles,epr-6557.61,1857106384,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6555.63,2137430700,24576,8192,1,0,8192;tiles,epr-6554.66,15' +
      '23175941,32768,8192,1,0,8192;tiles,epr-6553.65,3951208702,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sprites,e' +
      'pr-6547.110,876944136,32768,16384,1,0,16384;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'nprincesb|seganinj|7|0|Ninja Princess (Japan, 315-5051?, 128k Ver. bootleg?)|flicky||5051,255,220,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,544|maincpu,nprinces.001,3772' +
      '647228,0,16384,1,0,16384;maincpu,nprinces.002,656514175,16384,16384,1,0,16384;maincpu,epr-6552.96,4075729112,32768,16384,1,0,16384;sound,epr-6559.120,1511354606,0,8192,1,0,8192;tiles,epr-655' +
      '8.62,721021675,0,8192,1,0,8192;tiles,epr-6557.61,1857106384,8192,8192,1,0,8192;tiles,epr-6556.64,2046633719,16384,8192,1,0,8192;tiles,epr-6555.63,2137430700,24576,8192,1,0,8192;tiles,epr-655' +
      '4.66,1523175941,32768,8192,1,0,8192;tiles,epr-6553.65,3951208702,40960,8192,1,0,8192;sprites,epr-6546.117,2759349906,0,16384,1,0,16384;sprites,epr-6548.04,3186784449,16384,16384,1,0,16384;sp' +
      'rites,epr-6547.110,876944136,32768,16384,1,0,16384;sprites,epr-6549.05,3523573352,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256;lookup,nprinces.129,2926993250,256,256,1,0,' +
      '256;lookup,nprinces.123,3981526761,512,32,1,0,32',
    'imsorry||7|0|I''m Sorry (315-5110, US)|imsorry||5110,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6676.116,3943202175,0,16384,1,0,16384;maincpu,epr-6' +
      '677.109,3173272558,16384,16384,1,0,16384;maincpu,epr-6678.96,773241341,32768,16384,1,0,16384;sound,epr-6656.120,635688581,0,8192,1,0,8192;tiles,epr-6684.62,747500407,0,8192,1,0,8192;tiles,ep' +
      'r-6683.61,2302876744,8192,8192,1,0,8192;tiles,epr-6682.64,627741254,16384,8192,1,0,8192;tiles,epr-6681.63,1769263497,24576,8192,1,0,8192;tiles,epr-6680.66,279325142,32768,8192,1,0,8192;tiles' +
      ',epr-6674.65,339576892,40960,8192,1,0,8192;sprites,epr-6645.117,463562734,0,16384,1,0,16384;sprites,epr-6646.04,3990518486,16384,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'imsorryj|imsorry|7|0|Gonbee no I''m Sorry (315-5110, Japan)|imsorry||5110,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,32768;lookup,256|maincpu,epr-6647.116,3428684125,0,16384,1,' +
      '0,16384;maincpu,epr-6648.109,928468320,16384,16384,1,0,16384;maincpu,epr-6649.96,1599716846,32768,16384,1,0,16384;sound,epr-6656.120,635688581,0,8192,1,0,8192;tiles,epr-6655.62,3189732911,0,' +
      '8192,1,0,8192;tiles,epr-6654.61,3982458824,8192,8192,1,0,8192;tiles,epr-6653.64,2336769447,16384,8192,1,0,8192;tiles,epr-6652.63,1927371,24576,8192,1,0,8192;tiles,epr-6651.66,1323939302,3276' +
      '8,8192,1,0,8192;tiles,epr-6650.65,1070220308,40960,8192,1,0,8192;sprites,epr-6645.117,463562734,0,16384,1,0,16384;sprites,epr-6646.04,3990518486,16384,16384,1,0,16384;lookup,pr-5317.76,16863' +
      '27480,0,256,1,0,256',
    'teddybb||7|0|TeddyBoy Blues (315-5115, New Ver.)|teddybb||5155,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6768.116,1496940926,0,16384,1,0,16384;ma' +
      'incpu,epr-6769.109,346656221,16384,16384,1,0,16384;maincpu,epr-6770.96,1739638722,32768,16384,1,0,16384;sound,epr6748x.120,3265378461,0,8192,1,0,8192;tiles,epr-6747.62,2699406503,0,8192,1,0,' +
      '8192;tiles,epr-6746.61,3451354705,8192,8192,1,0,8192;tiles,epr-6745.64,212563395,16384,8192,1,0,8192;tiles,epr-6744.63,251187917,24576,8192,1,0,8192;tiles,epr-6743.66,3274728117,32768,8192,1' +
      ',0,8192;tiles,epr-6742.65,3294095557,40960,8192,1,0,8192;sprites,epr-6735.117,467884695,0,16384,1,0,16384;sprites,epr-6737.04,1800645242,16384,16384,1,0,16384;sprites,epr-6736.110,1448879568' +
      ',32768,16384,1,0,16384;sprites,epr-6738.05,3776325727,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'teddybbo|teddybb|7|0|TeddyBoy Blues (315-5115, Old Ver.)|teddybb||5155,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6739.116,2174975593,0,16384,1,0,' +
      '16384;maincpu,epr-6740.109,1901299881,16384,16384,1,0,16384;maincpu,epr-6741.96,3852947295,32768,16384,1,0,16384;sound,epr-6748.120,2468717007,0,8192,1,0,8192;tiles,epr-6747.62,2699406503,0,' +
      '8192,1,0,8192;tiles,epr-6746.61,3451354705,8192,8192,1,0,8192;tiles,epr-6745.64,212563395,16384,8192,1,0,8192;tiles,epr-6744.63,251187917,24576,8192,1,0,8192;tiles,epr-6743.66,3274728117,327' +
      '68,8192,1,0,8192;tiles,epr-6742.65,3294095557,40960,8192,1,0,8192;sprites,epr-6735.117,467884695,0,16384,1,0,16384;sprites,epr-6737.04,1800645242,16384,16384,1,0,16384;sprites,epr-6736.110,1' +
      '448879568,32768,16384,1,0,16384;sprites,epr-6738.05,3776325727,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'teddybboa|teddybb|7|0|TeddyBoy Blues (315-5111, Old Ver.)|teddybboa||5111,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6768.116,809730033,0,16384,1,' +
      '0,16384;maincpu,epr-6769.109,2555070449,16384,16384,1,0,16384;maincpu,epr-6770.96,3852947295,32768,16384,1,0,16384;sound,epr-6748.120,2468717007,0,8192,1,0,8192;tiles,epr-6747.62,2699406503,' +
      '0,8192,1,0,8192;tiles,epr-6746.61,3451354705,8192,8192,1,0,8192;tiles,epr-6745.64,212563395,16384,8192,1,0,8192;tiles,epr-6744.63,251187917,24576,8192,1,0,8192;tiles,epr-6743.66,3274728117,3' +
      '2768,8192,1,0,8192;tiles,epr-6742.65,3294095557,40960,8192,1,0,8192;sprites,epr-6735.117,467884695,0,16384,1,0,16384;sprites,epr-6737.04,1800645242,16384,16384,1,0,16384;sprites,epr-6736.110' +
      ',1448879568,32768,16384,1,0,16384;sprites,epr-6738.05,3776325727,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'teddybbobl|teddybb|7|0|TeddyBoy Blues (Old Ver. bootleg)|teddybb||5155,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,1.f2,2174975593,0,16384,1,0,16384;ma' +
      'incpu,2.j2,1901299881,16384,16384,1,0,16384;maincpu,3.k2,3852947295,32768,16384,1,0,16384;sound,6.e10,2468717007,0,8192,1,0,8192;tiles,11.r7,1440197367,0,16384,1,0,16384;tiles,10.r8,13865472' +
      '61,16384,16384,1,0,16384;tiles,9.r10,2155271075,32768,16384,1,0,16384;sprites,4.f3,467884695,0,16384,1,0,16384;sprites,6.k3,1800645242,16384,16384,1,0,16384;sprites,5.h3,1448879568,32768,163' +
      '84,1,0,16384;sprites,7.m3,3776325727,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'myhero||7|0|My Hero (US, not encrypted)|sys1pio||0,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6963b.116,1303349716,0,16384,1,0,16384;maincpu,epr-6' +
      '964a.109,3261171941,16384,16384,1,0,16384;maincpu,epr-6927.96,1018933092,32768,16384,1,0,16384;sound,epr-69xx.120,3793385,0,8192,1,0,8192;tiles,epr-6966.62,360645633,0,8192,1,0,8192;tiles,ep' +
      'r-6961.61,3193163335,8192,8192,1,0,8192;tiles,epr-6960.64,3174570922,16384,8192,1,0,8192;tiles,epr-6959.63,3154438042,24576,8192,1,0,8192;tiles,epr-6958.66,1901014054,32768,8192,1,0,8192;til' +
      'es,epr-6957.65,2157052178,40960,8192,1,0,8192;sprites,epr-6921.117,4053665185,0,16384,1,0,16384;sprites,epr-6923.04,2039000515,16384,16384,1,0,16384;sprites,epr-6922.110,938965624,32768,1638' +
      '4,1,0,16384;sprites,epr-6924.05,1119734006,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'sscandal|myhero|7|0|Seishun Scandal (315-5132, Japan)|myheroj||5132,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-6925b.116,4283751660,0,16384,1,0,16' +
      '384;maincpu,epr-6926a.109,1547824808,16384,16384,1,0,16384;maincpu,epr-6927.96,1018933092,32768,16384,1,0,16384;sound,epr-6934.120,2940629539,0,8192,1,0,8192;tiles,epr-6933.62,3878699062,0,8' +
      '192,1,0,8192;tiles,epr-6932.61,4124032986,8192,8192,1,0,8192;tiles,epr-6931.64,1503494023,16384,8192,1,0,8192;tiles,epr-6930.63,3412465346,24576,8192,1,0,8192;tiles,epr-6929.66,664889430,327' +
      '68,8192,1,0,8192;tiles,epr-6928.65,3234451364,40960,8192,1,0,8192;sprites,epr-6921.117,4053665185,0,16384,1,0,16384;sprites,epr-6923.04,2039000515,16384,16384,1,0,16384;sprites,epr-6922.110,' +
      '938965624,32768,16384,1,0,16384;sprites,epr-6924.05,1119734006,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'myherobl|myhero|7|0|My Hero (bootleg, 315-5132 encryption)|myheroj||5132,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,1.f2,3251852508,0,16384,1,0,16384;' +
      'maincpu,2.g2,1754046174,16384,16384,1,0,16384;maincpu,3.h2,1018933092,32768,16384,1,0,16384;sound,6.e10,2940629539,0,8192,1,0,8192;tiles,b13.r10,2588434865,0,16384,1,0,16384;tiles,b11.r7,225' +
      '387658,16384,16384,1,0,16384;tiles,x.r8,609449737,32768,16384,1,0,16384;sprites,4.f4,4053665185,0,16384,1,0,16384;sprites,x.h4,2039000515,16384,16384,1,0,16384;sprites,x.g4,938965624,32768,1' +
      '6384,1,0,16384;sprites,b7.k4,1119734006,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'myherok|myhero|7|0|Cheongchun Ilbeonji (Korea)|myheroj||2102284,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,ry-11.rom,1867288293,0,16384,1,0,16384;main' +
      'cpu,ry-09.rom,915604129,16384,16384,1,0,16384;maincpu,ry-07.rom,3102315054,32768,16384,1,0,16384;sound,epr-6934.120,2940629539,0,8192,1,0,8192;tiles,ry-04.rom,3753333059,0,16384,1,0,16384;ti' +
      'les,ry-03.rom,3479745698,16384,16384,1,0,16384;tiles,ry-02.rom,3506498287,32768,16384,1,0,16384;sprites,epr-6921.117,4053665185,0,16384,1,0,16384;sprites,epr-6923.04,2039000515,16384,16384,1' +
      ',0,16384;sprites,epr-6922.110,938965624,32768,16384,1,0,16384;sprites,epr-6924.05,1119734006,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    '4dwarrio||7|0|4-D Warriors (315-5162)|_4dwarrio||5162,255,254,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,4d.116,1416436679,0,16384,1,0,16384;maincpu,4d.109,40' +
      '43787971,16384,16384,1,0,16384;maincpu,4d.96,947658383,32768,16384,1,0,16384;sound,4d.120,1380040713,0,8192,1,0,8192;tiles,4d.62,4078644745,0,8192,1,0,8192;tiles,4d.61,1412491557,8192,8192,1' +
      ',0,8192;tiles,4d.64,2672042833,16384,8192,1,0,8192;tiles,4d.63,1664234173,24576,8192,1,0,8192;tiles,4d.66,1388290797,32768,8192,1,0,8192;tiles,4d.65,3921299032,40960,8192,1,0,8192;sprites,4d' +
      '.117,1131299137,0,16384,1,0,16384;sprites,4d.04,2340220143,16384,16384,1,0,16384;sprites,4d.110,1858443530,32768,16384,1,0,16384;sprites,4d.05,4078575210,49152,16384,1,0,16384;lookup,pr5317.' +
      '76,1686327480,0,256,1,0,256',
    'raflesia||7|270|Rafflesia (315-5162)|_4dwarrio||5162,255,252,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7411.116,2292238022,0,16384,1,0,16384;maincpu,epr-' +
      '7412.109,3552103903,16384,16384,1,0,16384;maincpu,epr-7413.96,3085338803,32768,16384,1,0,16384;sound,epr-7420.120,339244646,0,8192,1,0,8192;tiles,epr-7419.62,3218469708,0,8192,1,0,8192;tiles' +
      ',epr-7418.61,4174105014,8192,8192,1,0,8192;tiles,epr-7417.64,3862233532,16384,8192,1,0,8192;tiles,epr-7416.63,155080339,24576,8192,1,0,8192;tiles,epr-7415.66,445475798,32768,8192,1,0,8192;ti' +
      'les,epr-7414.65,1562440216,40960,8192,1,0,8192;sprites,epr-7407.117,4037001303,0,16384,1,0,16384;sprites,epr-7409.04,2174741944,16384,16384,1,0,16384;sprites,epr-7408.110,831124284,32768,163' +
      '84,1,0,16384;sprites,epr-7410.05,3470215049,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy||7|0|Wonder Boy (set 1, 315-5177)|wboy||5177,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7489.116,319769456,0,16384,1,0,16384;maincpu,epr-7490' +
      '.109,2657445683,16384,16384,1,0,16384;maincpu,epr-7491.96,528289534,32768,16384,1,0,16384;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-' +
      '7496.61,1868692977,8192,8192,1,0,8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles' +
      ',epr-7492.65,1626867377,40960,8192,1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,' +
      '1,0,16384;sprites,epr-7488.05,8138523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboyo|wboy|7|0|Wonder Boy (set 2, 315-5135)|wboyo||5135,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7532.116,1372747060,0,16384,1,0,16384;maincpu,e' +
      'pr-7533.109,3801947345,16384,16384,1,0,16384;maincpu,epr-7534.96,528289534,32768,16384,1,0,16384;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;til' +
      'es,epr-7496.61,1868692977,8192,8192,1,0,8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,819' +
      '2;tiles,epr-7492.65,1626867377,40960,8192,1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768' +
      ',16384,1,0,16384;sprites,epr-7488.05,8138523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy3|wboy|7|0|Wonder Boy (set 3, 315-5135)|wboyo||5135,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,wb_1,3178229577,0,16384,1,0,16384;maincpu,wb_2,1082' +
      '242596,16384,16384,1,0,16384;maincpu,wb_3,3297381942,32768,16384,1,0,16384;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,1868692' +
      '977,8192,8192,1,0,8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.65,16' +
      '26867377,40960,8192,1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,1,0,16384;sprit' +
      'es,epr-7488.05,8138523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy4|wboy|7|0|Wonder Boy (315-5162, 4-D Warriors Conversion)|_4dwarrio||5162,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,epr-7622.ic1,1219674118,0,327' +
      '68,1,0,32768;maincpu,epr-7621.ic2,1181527601,32768,32768,1,0,32768;sound,epr-7583.126,2570275644,0,32768,1,0,32768;tiles,epr-7610.ic62,377868906,0,16384,1,0,16384;tiles,epr-7609.ic64,2280438' +
      '355,16384,16384,1,0,16384;tiles,epr-7608.ic66,3893539820,32768,16384,1,0,16384;sprites,epr-7578.87,1878090623,0,32768,1,0,32768;sprites,epr-7577.86,1488154718,32768,32768,1,0,32768;lookup,pr' +
      '-5317.76,1686327480,0,256,1,0,256',
    'wboyu|wboy|7|0|Wonder Boy (prototype?)|sys1pio||0,190,255,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,ic116_89.bin,1943588592,0,16384,1,0,16384;maincpu,ic109_9' +
      '0.bin,693397544,16384,16384,1,0,16384;maincpu,ic096_91.bin,3340000298,32768,16384,1,0,16384;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,ep' +
      'r-7496.61,1868692977,8192,8192,1,0,8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;til' +
      'es,epr-7492.65,1626867377,40960,8192,1,0,8192;sprites,ic117_85.bin,518613736,0,16384,1,0,16384;sprites,ic004_87.bin,295122363,16384,16384,1,0,16384;sprites,ic110_86.bin,651229892,32768,16384' +
      ',1,0,16384;sprites,ic005_88.bin,637723929,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboy5|wboy|7|0|Wonder Boy (set 5, bootleg)|wboyo||5135,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,wb1.ic116,1818706044,0,16384,1,0,16384;maincpu,wb_2,' +
      '1082242596,16384,16384,1,0,16384;maincpu,wb_3,3297381942,32768,16384,1,0,16384;sound,epr-7498.120,2024676987,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,186' +
      '8692977,8192,8192,1,0,8192;tiles,epr-7495.64,1779248173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.6' +
      '5,1626867377,40960,8192,1,0,8192;sprites,epr-7485.117,3263764258,0,16384,1,0,16384;sprites,epr-7487.04,758792731,16384,16384,1,0,16384;sprites,epr-7486.110,2372021328,32768,16384,1,0,16384;s' +
      'prites,epr-7488.05,8138523,49152,16384,1,0,16384;lookup,pr-5317.76,1686327480,0,256,1,0,256',
    'wboyub|wboy|7|0|Wonder Boy (US bootleg)|wboy||5177,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,1.bin,117861231,0,32768,1,0,32768;maincpu,epr-7491.96,52' +
      '8289534,32768,16384,1,0,16384;sound,epr-7498a.3,3247972444,0,8192,1,0,8192;tiles,epr-7497.62,148244938,0,8192,1,0,8192;tiles,epr-7496.61,1868692977,8192,8192,1,0,8192;tiles,epr-7495.64,17792' +
      '48173,16384,8192,1,0,8192;tiles,epr-7494.63,2833416647,24576,8192,1,0,8192;tiles,epr-7493.66,2301648372,32768,8192,1,0,8192;tiles,epr-7492.65,1626867377,40960,8192,1,0,8192;sprites,4.bin,233' +
      '5253734,0,16384,1,0,32768;sprites,4.bin,2335253734,32768,16384,1,16384,32768;sprites,5.bin,3075635431,16384,16384,1,0,32768;sprites,5.bin,3075635431,49152,16384,1,16384,32768;lookup,pr-5317.' +
      '76,1686327480,0,256,1,0,256',
    'wboyblt|wboy|7|0|Wonder Boy (Tecfri bootleg)|wboyo||5135,255,236,0,0|maincpu,65536;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,1.bin,1742057298,0,16384,1,0,16384;maincpu,2.bin,3' +
      '771951202,16384,16384,1,0,16384;maincpu,3.bin,2377779885,32768,16384,1,0,16384;sound,14.bin,2024676987,0,8192,1,0,8192;tiles,9.bin,148244938,0,8192,1,0,8192;tiles,8.bin,1868692977,8192,8192,' +
      '1,0,8192;tiles,11.bin,1779248173,16384,8192,1,0,8192;tiles,10.bin,2833416647,24576,8192,1,0,8192;tiles,13.bin,2301648372,32768,8192,1,0,8192;tiles,12.bin,1626867377,40960,8192,1,0,8192;sprit' +
      'es,4.bin,3263764258,0,16384,1,0,16384;sprites,6.bin,758792731,16384,16384,1,0,16384;sprites,5.bin,2372021328,32768,16384,1,0,16384;sprites,7.bin,8138523,49152,16384,1,0,16384;lookup,pr-5317.' +
      '76,1686327480,0,256,1,0,256',
    'blockgal||7|90|Block Gal (MC-8123B, 317-0029)|blockgal||8123,255,214,0,0|maincpu,65536;key,8192;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,bg.116,2845516570,0,16384,1,0,16384;m' +
      'aincpu,bg.109,2796909525,16384,16384,1,0,16384;key,317-0029.key,890077075,0,8192,1,0,8192;sound,bg.120,3628661503,0,8192,1,0,8192;tiles,bg.62,2118034667,0,8192,1,0,8192;tiles,bg.61,130572790' +
      '1,8192,8192,1,0,8192;tiles,bg.64,389449315,16384,8192,1,0,8192;tiles,bg.63,210486276,24576,8192,1,0,8192;tiles,bg.66,729662714,32768,8192,1,0,8192;tiles,bg.65,3977384710,40960,8192,1,0,8192;' +
      'sprites,bg.117,3919366432,0,16384,1,0,16384;sprites,bg.04,556816376,16384,16384,1,0,16384;sprites,bg.110,105677100,32768,16384,1,0,16384;sprites,bg.05,48279616,49152,16384,1,0,16384;lookup,p' +
      'r5317.76,1686327480,0,256,1,0,256',
    'hvymetal||7|0|Heavy Metal (315-5135)|wboyo||70671,255,124,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-6790a.1,1494834105,0,32768,1,0,32768;main' +
      'cpu,epr-6789a.2,2212614538,65536,32768,1,0,32768;maincpu,epr-6788a.3,1859059031,98304,32768,1,0,32768;sound,epr-6787.120,3058354160,0,32768,1,0,32768;tiles,epr-6795.62,1487130680,0,16384,1,0' +
      ',16384;tiles,epr-6796.61,3635448405,16384,16384,1,0,16384;tiles,epr-6793.64,1215563714,32768,16384,1,0,16384;tiles,epr-6794.63,2313893779,49152,16384,1,0,16384;tiles,epr-6791.66,2816266306,6' +
      '5536,16384,1,0,16384;tiles,epr-6792.65,3502136883,81920,16384,1,0,16384;sprites,epr-6778.117,183900910,0,32768,1,0,32768;sprites,epr-6777.110,2446827927,32768,32768,1,0,32768;sprites,epr-678' +
      '0.4,1437801973,65536,32768,1,0,32768;sprites,epr-6779.5,3761908520,98304,32768,1,0,32768;color,pr7036.3,342824699,0,256,1,0,256;color,pr7035.2,1353843181,256,256,1,0,256;color,pr7034.1,37532' +
      '42937,512,256,1,0,256;lookup,pr5317p.4,1686327480,0,256,1,0,256',
    'gardia||7|270|Gardia (317-0006)|gardia||82542,255,124,0,0|maincpu,131072;sound,65536;tiles,49152;sprites,131072;color,768;lookup,256|maincpu,epr-10255.1,2301110891,0,32768,1,0,32768;maincpu,' +
      'epr-10254.2,673625816,65536,32768,1,0,32768;maincpu,epr-10253.3,2031166991,98304,32768,1,0,32768;sound,epr-10243.120,2267154016,0,16384,1,0,16384;tiles,epr-10249.61,1309331698,0,16384,1,0,16' +
      '384;tiles,epr-10248.64,890622244,16384,16384,1,0,16384;tiles,epr-10247.66,1411257685,32768,16384,1,0,16384;sprites,epr-10234.117,2322263347,0,32768,1,0,32768;sprites,epr-10233.110,3307701459' +
      ',32768,32768,1,0,32768;sprites,epr-10236.04,3009065511,65536,32768,1,0,32768;sprites,epr-10235.5,6959441,98304,32768,1,0,32768;color,pr-7345.3,2397966194,0,256,1,0,256;color,pr-7344.2,104829' +
      '2311,256,256,1,0,256;color,pr-7343.1,924599462,512,256,1,0,256;lookup,pr5317.4,1686327480,0,256,1,0,256',
    'brain||7|0|Brain|sys1pio||65536,255,252,0,0|maincpu,131072;sound,65536;tiles,49152;sprites,131072;color,768;lookup,256|maincpu,brain.1,757787697,0,32768,1,0,32768;maincpu,brain.2,2164951733,' +
      '65536,32768,1,0,32768;maincpu,brain.2,2164951733,32768,32768,1,0,32768;maincpu,brain.3,2585941556,98304,32768,1,0,32768;sound,brain.120,3353674360,0,32768,1,0,32768;tiles,brain.62,2110661378' +
      ',0,16384,1,0,16384;tiles,brain.64,2095071187,16384,16384,1,0,16384;tiles,brain.66,3931386431,32768,16384,1,0,16384;sprites,brain.117,2466214308,0,32768,1,0,32768;sprites,brain.110,2713208812' +
      ',32768,32768,1,0,32768;sprites,brain.4,4247692603,65536,32768,1,0,32768;color,bprom.3,2397966194,0,256,1,0,256;color,bprom.2,1048292311,256,256,1,0,256;color,bprom.1,924599462,512,256,1,0,25' +
      '6;lookup,pr5317.76,1686327480,0,256,1,0,256',
    'choplift||8|0|Choplifter (8751 315-5151)|choplift||262144,220,255,0,0|maincpu,131072;sound,65536;mcu,4096;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-7124.ic90,1737317441,0,3' +
      '2768,1,0,32768;maincpu,epr-7125.ic91,4113052824,65536,32768,1,0,32768;maincpu,epr-7126.ic92,3687944875,98304,32768,1,0,32768;sound,epr-7130.ic126,879423768,0,32768,1,0,32768;mcu,315-5151.ic7' +
      '4,326608623,0,4096,1,0,4096;tiles,epr-7127.ic4,510693229,0,32768,1,0,32768;tiles,epr-7128.ic5,3106072455,32768,32768,1,0,32768;tiles,epr-7129.ic6,3174788718,65536,32768,1,0,32768;sprites,epr' +
      '-7121.ic87,4072181619,0,32768,1,0,32768;sprites,epr-7120.ic86,1367179219,32768,32768,1,0,32768;sprites,epr-7123.ic89,2400625411,65536,32768,1,0,32768;sprites,epr-7122.ic88,2090070368,98304,3' +
      '2768,1,0,32768;color,pr7119.ic20,2997364239,0,256,1,0,256;color,pr7118.ic14,1765679303,256,256,1,0,256;color,pr7117.ic8,1092890750,512,256,1,0,256;lookup,pr5317.ic28,1686327480,0,256,1,0,256',
    'chopliftu|choplift|8|0|Choplifter (unprotected)|sys2row||262144,220,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-7152.ic90,4266252350,0,3276' +
      '8,1,0,32768;maincpu,epr-7153.ic91,1214871142,65536,32768,1,0,32768;maincpu,epr-7154.ic92,1456874026,98304,32768,1,0,32768;sound,epr-7130.ic126,879423768,0,32768,1,0,32768;tiles,epr-7127.ic4,' +
      '510693229,0,32768,1,0,32768;tiles,epr-7128.ic5,3106072455,32768,32768,1,0,32768;tiles,epr-7129.ic6,3174788718,65536,32768,1,0,32768;sprites,epr-7121.ic87,4072181619,0,32768,1,0,32768;sprites' +
      ',epr-7120.ic86,1367179219,32768,32768,1,0,32768;sprites,epr-7123.ic89,2400625411,65536,32768,1,0,32768;sprites,epr-7122.ic88,2090070368,98304,32768,1,0,32768;color,pr7119.ic20,2997364239,0,2' +
      '56,1,0,256;color,pr7118.ic14,1765679303,256,256,1,0,256;color,pr7117.ic8,1092890750,512,256,1,0,256;lookup,pr5317.ic28,1686327480,0,256,1,0,256',
    'chopliftbl|choplift|8|0|Choplifter (bootleg)|sys2row||262144,220,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,ep7124bl.90,1906538802,0,32768,1,0' +
      ',32768;maincpu,epr-7125.91,4113052824,65536,32768,1,0,32768;maincpu,epr-7126.92,3687944875,98304,32768,1,0,32768;sound,epr-7130.126,879423768,0,32768,1,0,32768;tiles,epr-7127.4,510693229,0,3' +
      '2768,1,0,32768;tiles,epr-7128.5,3106072455,32768,32768,1,0,32768;tiles,epr-7129.6,3174788718,65536,32768,1,0,32768;sprites,epr-7121.87,4072181619,0,32768,1,0,32768;sprites,epr-7120.86,136717' +
      '9219,32768,32768,1,0,32768;sprites,epr-7123.89,2400625411,65536,32768,1,0,32768;sprites,epr-7122.88,2090070368,98304,32768,1,0,32768;color,pr7119.20,2997364239,0,256,1,0,256;color,pr7118.14,' +
      '1765679303,256,256,1,0,256;color,pr7117.8,1092890750,512,256,1,0,256;lookup,pr5317.28,1686327480,0,256,1,0,256',
    'gardiab|gardia|8|270|Gardia (317-0007?, bootleg)|gardiab||82543,255,124,0,0|maincpu,131072;sound,65536;tiles,49152;sprites,131072;color,768;lookup,256|maincpu,gardiabl.5,545234107,0,32768,1,' +
      '0,32768;maincpu,gardiabl.6,3001877980,65536,32768,1,0,32768;maincpu,gardiabl.7,172557704,98304,32768,1,0,32768;sound,epr-10243.120,2267154016,0,16384,1,0,16384;tiles,gardiabl.8,914135575,0,1' +
      '6384,1,0,16384;tiles,gardiabl.9,356580656,16384,16384,1,0,16384;tiles,gardiabl.10,3855200016,32768,16384,1,0,16384;sprites,epr-10234.117,2322263347,0,32768,1,0,32768;sprites,epr-10233.110,33' +
      '07701459,32768,32768,1,0,32768;sprites,epr-10236.04,3009065511,65536,32768,1,0,32768;sprites,epr-10235.5,6959441,98304,32768,1,0,32768;color,pr-7345.3,2397966194,0,256,1,0,256;color,pr-7344.' +
      '2,1048292311,256,256,1,0,256;color,pr-7343.1,924599462,512,256,1,0,256;lookup,pr5317.4,1686327480,0,256,1,0,256',
    'gardiaj|gardia|8|270|Gardia (Japan, 317-0006)|gardiaj||82542,255,124,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-10250.ic90,3380167591,0,32768,' +
      '1,0,32768;maincpu,epr-10251.ic91,3001877980,65536,32768,1,0,32768;maincpu,epr-10252.ic92,172557704,98304,32768,1,0,32768;sound,epr-10243.ic126,2267154016,0,16384,1,0,16384;tiles,epr-10240.ic' +
      '4,2576146576,0,32768,1,0,32768;tiles,epr-10241.ic5,2175470343,32768,32768,1,0,32768;tiles,epr-10242.ic6,767870151,65536,32768,1,0,32768;sprites,epr-10234.ic87,2322263347,0,32768,1,0,32768;sp' +
      'rites,epr-10233.ic86,3307701459,32768,32768,1,0,32768;sprites,epr-10236.ic89,3009065511,65536,32768,1,0,32768;sprites,epr-10235.ic88,6959441,98304,32768,1,0,32768;color,pr-7345.ic20,23979661' +
      '94,0,256,1,0,256;color,pr-7344.ic14,1048292311,256,256,1,0,256;color,pr-7343.ic8,924599462,512,256,1,0,256;lookup,pr5317.ic28,1686327480,0,256,1,0,256',
    'wboysys2|wboy|8|0|Wonder Boy (system 2, set 1, 315-5177)|wboysys2||5177,236,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,65536;color,768;lookup,256|maincpu,epr-7580.90,3600361381,0' +
      ',32768,1,0,32768;maincpu,epr-7579.91,2322549504,65536,32768,1,0,32768;sound,epr-7583.126,2570275644,0,32768,1,0,32768;tiles,epr-7581.4,3646252541,0,32768,1,0,32768;tiles,epr-7582.5,144367481' +
      '6,32768,32768,1,0,32768;tiles,epr-7607.6,3174489859,65536,32768,1,0,32768;sprites,epr-7578.87,1878090623,0,32768,1,0,32768;sprites,epr-7577.86,1488154718,32768,32768,1,0,32768;color,pr-7345.' +
      'ic20,2397966194,0,256,1,0,256;color,pr-7344.ic14,1048292311,256,256,1,0,256;color,pr-7343.ic8,924599462,512,256,1,0,256;lookup,pr-5317.28,1686327480,0,256,1,0,256',
    'wboysys2a|wboy|8|0|Wonder Boy (system 2, set 2, 315-5176)|wboysys2a||5176,236,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,65536;color,768;lookup,256|maincpu,epr-7625.90,1135858005' +
      ',0,32768,1,0,32768;maincpu,epr-7626.91,2322549504,65536,32768,1,0,32768;sound,epr-7583.126,2570275644,0,32768,1,0,32768;tiles,epr-7581.4,3646252541,0,32768,1,0,32768;tiles,epr-7582.5,1443674' +
      '816,32768,32768,1,0,32768;tiles,epr-7607.6,3174489859,65536,32768,1,0,32768;sprites,epr-7578.87,1878090623,0,32768,1,0,32768;sprites,epr-7577.86,1488154718,32768,32768,1,0,32768;color,pr-734' +
      '5.20,2397966194,0,256,1,0,256;color,pr-7344.14,1048292311,256,256,1,0,256;color,pr-7343.8,924599462,512,256,1,0,256;lookup,pr-5317.28,1686327480,0,256,1,0,256',
    'tokisens||8|90|Toki no Senshi - Chrono Soldier (MC-8123, 317-0040)|sys2x||8123,252,255,0,0|maincpu,131072;key,8192;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-109' +
      '61.ic90,1550959107,0,32768,1,0,32768;maincpu,epr-10962.ic91,3683680483,65536,32768,1,0,32768;maincpu,epr-10963.ic92,3514489151,98304,32768,1,0,32768;key,317-0040.key,3803611094,0,8192,1,0,81' +
      '92;sound,epr-10967.ic126,2543217650,0,32768,1,0,32768;tiles,epr-10964.ic4,632249491,0,32768,1,0,32768;tiles,epr-10965.ic5,3431905690,32768,32768,1,0,32768;tiles,epr-10966.ic6,2127504473,6553' +
      '6,32768,1,0,32768;sprites,epr-10958.ic87,3143818184,0,32768,1,0,32768;sprites,epr-10957.ic86,1321560160,32768,32768,1,0,32768;sprites,epr-10960.ic89,2282622276,65536,32768,1,0,32768;sprites,' +
      'epr-10959.ic88,1307419791,98304,32768,1,0,32768;color,pr10956.ic20,4246452874,0,256,1,0,256;color,pr10955.ic14,1924357623,256,256,1,0,256;color,pr10954.ic8,3080210535,512,256,1,0,256;lookup,' +
      'pr-5317.ic28,1686327480,0,256,1,0,256',
    'tokisensa|tokisens|8|90|Toki no Senshi - Chrono Soldier (prototype?)|sys2||0,254,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,ic90,342275613,0,3' +
      '2768,1,0,32768;maincpu,ic91,2823266193,65536,32768,1,0,32768;maincpu,ic92,3071884089,98304,32768,1,0,32768;sound,epr-10967.ic126,2543217650,0,32768,1,0,32768;tiles,ic4,2417211484,0,32768,1,0' +
      ',32768;tiles,ic5,3832896710,32768,32768,1,0,32768;tiles,ic6,1539292620,65536,32768,1,0,32768;sprites,ic87,4230728663,0,32768,1,0,32768;sprites,epr-10957.ic86,1321560160,32768,32768,1,0,32768' +
      ';sprites,epr-10960.ic89,2282622276,65536,32768,1,0,32768;sprites,epr-10959.ic88,1307419791,98304,32768,1,0,32768;color,ic20,2397966194,0,256,1,0,256;color,ic14,1048292311,256,256,1,0,256;col' +
      'or,ic8,924599462,512,256,1,0,256;lookup,pr-5317.ic28,1686327480,0,256,1,0,256',
    'wbml||8|0|Wonder Boy: Monster Land (Japan New Ver., MC-8123, 317-0043)|sys2x||8123,254,255,0,0|maincpu,131072;key,8192;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr' +
      '-11031a.90,3174255077,0,32768,1,0,32768;maincpu,epr-11032.91,2634268082,65536,32768,1,0,32768;maincpu,epr-11033.92,1886818396,98304,32768,1,0,32768;key,317-0043.key,3813977084,0,8192,1,0,819' +
      '2;sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,epr-11034.4,933365629,0,32768,1,0,32768;tiles,epr-11035.5,3455230491,32768,32768,1,0,32768;tiles,epr-11036.6,1682343930,65536,32768,1' +
      ',0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,347' +
      '0564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256' +
      ',1,0,256',
    'wbmljo|wbml|8|0|Wonder Boy: Monster Land (Japan Old Ver., MC-8123, 317-0043)|sys2x||8123,254,255,0,0|maincpu,131072;key,8192;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|mainc' +
      'pu,epr-11031.90,1233043380,0,32768,1,0,32768;maincpu,epr-11032.91,2634268082,65536,32768,1,0,32768;maincpu,epr-11033.92,1886818396,98304,32768,1,0,32768;key,317-0043.key,3813977084,0,8192,1,' +
      '0,8192;sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,epr-11034.4,933365629,0,32768,1,0,32768;tiles,epr-11035.5,3455230491,32768,32768,1,0,32768;tiles,epr-11036.6,1682343930,65536,32' +
      '768,1,0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.8' +
      '8,3470564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,' +
      '0,256,1,0,256',
    'wbmljb|wbml|8|0|Wonder Boy: Monster Land (Japan bootleg)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,wbml.01,1716004408,13107' +
      '2,32768,1,0,65536;maincpu,wbml.01,1716004408,0,32768,1,32768,65536;maincpu,m-6.bin,2349387025,196608,32768,1,0,65536;maincpu,m-6.bin,2349387025,65536,32768,1,32768,65536;maincpu,m-7.bin,2941' +
      '31459,229376,32768,1,0,65536;maincpu,m-7.bin,294131459,98304,32768,1,32768,65536;sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,epr-11034.4,933365629,0,32768,1,0,32768;tiles,epr-1103' +
      '5.5,3455230491,32768,32768,1,0,32768;tiles,epr-11036.6,1682343930,65536,32768,1,0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768' +
      ';sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,3470564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,' +
      '256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'wbmlb|wbml|8|0|Wonder Boy: Monster Land (English bootleg set 1)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,wbml.01,171600440' +
      '8,131072,32768,1,0,65536;maincpu,wbml.01,1716004408,0,32768,1,32768,65536;maincpu,wbml.02,1215589302,196608,32768,1,0,65536;maincpu,wbml.02,1215589302,65536,32768,1,32768,65536;maincpu,wbml.' +
      '03,3581651114,229376,32768,1,0,65536;maincpu,wbml.03,3581651114,98304,32768,1,32768,65536;sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,wbml.08,3152702206,0,32768,1,0,32768;tiles,wb' +
      'ml.09,2002156865,32768,32768,1,0,32768;tiles,wbml.10,2771385309,65536,32768,1,0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;s' +
      'prites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,3470564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,25' +
      '6;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'wbmlb2|wbml|8|0|Wonder Boy: Monster Land (English bootleg set 4)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,m5.e8,1716004408' +
      ',131072,32768,1,0,65536;maincpu,m5.e8,1716004408,0,32768,1,32768,65536;maincpu,m6.f8,3227399770,196608,32768,1,0,65536;maincpu,m6.f8,3227399770,65536,32768,1,32768,65536;maincpu,m7.g8,340988' +
      '1174,229376,32768,1,0,65536;maincpu,m7.g8,3409881174,98304,32768,1,32768,65536;sound,m8,2051990917,0,32768,1,0,32768;tiles,m11.g19,3152702206,0,32768,1,0,32768;tiles,m10.f19,2002156865,32768' +
      ',32768,1,0,32768;tiles,m9.e19,2771385309,65536,32768,1,0,32768;sprites,m2.b8,2936748402,0,32768,1,0,32768;sprites,m1.a8,217413329,32768,32768,1,0,32768;sprites,m4.d8,4032822390,65536,32768,1' +
      ',0,32768;sprites,m3.c8,3470564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,' +
      'pr5317.37,1686327480,0,256,1,0,256',
    'wbmlbg|wbml|8|0|Wonder Boy: Monster Land (English bootleg set 2)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,galaxy.ic90,1716' +
      '004408,131072,32768,1,0,65536;maincpu,galaxy.ic90,1716004408,0,32768,1,32768,65536;maincpu,galaxy.ic91,2309532563,196608,32768,1,0,65536;maincpu,galaxy.ic91,2309532563,65536,32768,1,32768,65' +
      '536;maincpu,galaxy.ic92,971010694,229376,32768,1,0,32768;maincpu,galaxy.ic92,971010694,98304,32768,1,0,32768;sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,galaxy.ic4,2876624982,0,32' +
      '768,1,0,32768;tiles,galaxy.ic6,1807083009,32768,32768,1,0,32768;tiles,galaxy.ic5,1007800657,65536,32768,1,0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,66254' +
      '0061,32768,32768,1,0,32768;sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,3470564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.' +
      '14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'wbmlbge|wbml|8|0|Wonder Boy: Monster Land (English bootleg set 3)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,3.k3,3036220124' +
      ',131072,32768,1,0,65536;maincpu,3.k3,3036220124,0,32768,1,32768,65536;maincpu,2.k4,412533147,196608,32768,1,0,65536;maincpu,2.k4,412533147,65536,32768,1,32768,65536;maincpu,1.k4,243433235,22' +
      '9376,32768,1,0,65536;maincpu,1.k4,243433235,98304,32768,1,32768,65536;sound,11.d9,2051990917,0,32768,1,0,32768;tiles,8.y6,2876624982,0,32768,1,0,32768;tiles,9.y5,1807083009,32768,32768,1,0,3' +
      '2768;tiles,10.y5,1007800657,65536,32768,1,0,32768;sprites,5.k2,2936748402,0,32768,1,0,32768;sprites,4.k2,662540061,32768,32768,1,0,32768;sprites,7.k1,4032822390,65536,32768,1,0,32768;sprites' +
      ',6.k1,3470564449,98304,32768,1,0,32768;color,3.z8,654668440,0,256,1,0,256;color,2.y8,1105516651,256,256,1,0,256;color,1.x8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'wbmlvc|wbml|8|0|Wonder Boy: Monster Land (English, Virtual Console)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,vc.ic90,15494' +
      '5618,131072,32768,1,0,65536;maincpu,vc.ic90,154945618,0,32768,1,32768,65536;maincpu,vc.ic91,2123841230,196608,32768,1,0,65536;maincpu,vc.ic91,2123841230,65536,32768,1,32768,65536;maincpu,vc.' +
      'ic92,845553278,229376,32768,1,0,32768;maincpu,vc.ic92,845553278,98304,32768,1,0,32768;sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,vc.ic4,2181819993,0,32768,1,0,32768;tiles,vc.ic5,' +
      '2845918334,32768,32768,1,0,32768;tiles,vc.ic6,898639520,65536,32768,1,0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;sprites,e' +
      'pr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,3470564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,' +
      'pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'wbmlvcd|wbml|8|0|Wonder Boy: Monster Land (decrypted bootleg of English, Virtual Console release)|wbmlb||0,254,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,' +
      '256|maincpu,wbmlvcd.ic90,4190129159,0,32768,1,0,32768;maincpu,wbmlvcd.ic91,2266397271,65536,32768,1,0,32768;maincpu,wbmlvcd.ic92,4290158210,98304,32768,1,0,32768;sound,epr-11037.126,20519909' +
      '17,0,32768,1,0,32768;tiles,vc.ic4,2181819993,0,32768,1,0,32768;tiles,vc.ic5,2845918334,32768,32768,1,0,32768;tiles,vc.ic6,898639520,65536,32768,1,0,32768;sprites,epr-11028.87,2936748402,0,32' +
      '768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,3470564449,98304,32768,1,0,32768;color,pr11026.2' +
      '0,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'wbmld|wbml|8|0|Wonder Boy: Monster Land (decrypted bootleg of Japan New Ver., MC-8123, 317-0043)|wbmlb||0,254,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup,2' +
      '56|maincpu,decrypted_epr-11031a.90,2879663799,0,32768,1,0,32768;maincpu,decrypted_epr-11032.91,454395973,65536,32768,1,0,32768;maincpu,decrypted_epr-11033.92,971010694,98304,32768,1,0,32768;' +
      'sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,epr-11034.4,933365629,0,32768,1,0,32768;tiles,epr-11035.5,3455230491,32768,32768,1,0,32768;tiles,epr-11036.6,1682343930,65536,32768,1,0' +
      ',32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,34705' +
      '64449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1' +
      ',0,256',
    'wbmljod|wbml|8|0|Wonder Boy: Monster Land (decrypted bootleg of Japan Old Ver., MC-8123, 317-0043)|wbmlb||0,254,255,0,0|maincpu,131072;sound,65536;tiles,98304;sprites,131072;color,768;lookup' +
      ',256|maincpu,decrypted_epr-11031.90,2483762623,0,32768,1,0,32768;maincpu,decrypted_epr-11032.91,454395973,65536,32768,1,0,32768;maincpu,decrypted_epr-11033.92,971010694,98304,32768,1,0,32768' +
      ';sound,epr-11037.126,2051990917,0,32768,1,0,32768;tiles,epr-11034.4,933365629,0,32768,1,0,32768;tiles,epr-11035.5,3455230491,32768,32768,1,0,32768;tiles,epr-11036.6,1682343930,65536,32768,1,' +
      '0,32768;sprites,epr-11028.87,2936748402,0,32768,1,0,32768;sprites,epr-11027.86,662540061,32768,32768,1,0,32768;sprites,epr-11030.89,4032822390,65536,32768,1,0,32768;sprites,epr-11029.88,3470' +
      '564449,98304,32768,1,0,32768;color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,' +
      '1,0,256',
    'wbmlh|wbml|8|0|Wonder Boy: Monster Land (English, difficulty hack)|wbmlb||131072,254,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,6,449738912,13' +
      '1072,32768,1,0,65536;maincpu,6,449738912,0,32768,1,32768,65536;maincpu,5,1520871688,196608,32768,1,0,65536;maincpu,5,1520871688,65536,32768,1,32768,65536;maincpu,4,3409881174,229376,32768,1,' +
      '0,65536;maincpu,4,3409881174,98304,32768,1,32768,65536;sound,11,2051990917,0,32768,1,0,32768;tiles,3,2876624982,0,32768,1,0,32768;tiles,2,1807083009,32768,32768,1,0,32768;tiles,1,1007800657,' +
      '65536,32768,1,0,32768;sprites,9,2936748402,0,32768,1,0,32768;sprites,10,662540061,32768,32768,1,0,32768;sprites,7,4032822390,65536,32768,1,0,32768;sprites,8,3470564449,98304,32768,1,0,32768;' +
      'color,pr11026.20,654668440,0,256,1,0,256;color,pr11025.14,1105516651,256,256,1,0,256;color,pr11024.8,148314452,512,256,1,0,256;lookup,pr5317.37,1686327480,0,256,1,0,256',
    'dakkochn||8|0|DakkoChan House (MC-8123B, 317-5014)|sys2x||8123,255,255,0,0|maincpu,131072;key,8192;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-11224.ic90,26792159' +
      '15,0,32768,1,0,32768;maincpu,epr-11225.ic91,3309369826,65536,32768,1,0,32768;key,317-5014.key,3147691437,0,8192,1,0,8192;sound,epr-11229.ic126,3239463120,0,32768,1,0,32768;tiles,epr-11226.ic' +
      '4,1035743096,0,32768,1,0,32768;tiles,epr-11227.ic5,873819789,32768,32768,1,0,32768;tiles,epr-11228.ic6,4258607679,65536,32768,1,0,32768;sprites,epr-11221.ic87,4188293398,0,32768,1,0,32768;sp' +
      'rites,epr-11220.ic86,2227762866,32768,32768,1,0,32768;sprites,epr-11223.ic89,1401609301,65536,32768,1,0,32768;sprites,epr-11222.ic88,872067250,98304,32768,1,0,32768;color,pr-11219.ic20,11724' +
      '60249,0,256,1,0,256;color,pr-11218.ic14,1054489115,256,256,1,0,256;color,pr-11217.ic8,1239146120,512,256,1,0,256;lookup,pr-5317.ic37,1686327480,0,256,1,0,256',
    'blockgalb|blockgal|8|90|Block Gal (bootleg)|blockgalb||0,214,255,0,0|maincpu,98304;sound,65536;tiles,49152;sprites,65536;lookup,256|maincpu,ic62,1707374198,65536,32768,1,0,65536;maincpu,ic62' +
      ',1707374198,0,32768,1,32768,65536;sound,bg.120,3628661503,0,8192,1,0,8192;tiles,bg.62,2118034667,0,8192,1,0,8192;tiles,bg.61,1305727901,8192,8192,1,0,8192;tiles,bg.64,389449315,16384,8192,1,' +
      '0,8192;tiles,bg.63,210486276,24576,8192,1,0,8192;tiles,bg.66,729662714,32768,8192,1,0,8192;tiles,bg.65,3977384710,40960,8192,1,0,8192;sprites,bg.117,3919366432,0,16384,1,0,16384;sprites,bg.0' +
      '4,556816376,16384,16384,1,0,16384;sprites,bg.110,105677100,32768,16384,1,0,16384;sprites,bg.05,48279616,49152,16384,1,0,16384;lookup,pr5317.76,1686327480,0,256,1,0,256',
    'ufosensi||8|0|Ufo Senshi Yohko Chan (MC-8123, 317-0064)|ufosensi||270267,141,255,0,0|maincpu,131072;key,8192;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,epr-11661.90,' +
      '4091778274,0,32768,1,0,32768;maincpu,epr-11662.91,204357920,65536,32768,1,0,32768;maincpu,epr-11663.92,1159064494,98304,32768,1,0,32768;key,317-0064.key,3660738358,0,8192,1,0,8192;sound,epr-' +
      '11667.126,285977513,0,32768,1,0,32768;tiles,epr-11664.4,454804437,0,32768,1,0,32768;tiles,epr-11665.5,911808330,32768,32768,1,0,32768;tiles,epr-11666.6,2581383059,65536,32768,1,0,32768;sprit' +
      'es,epr-11658.87,995762423,0,32768,1,0,32768;sprites,epr-11657.86,17793449,32768,32768,1,0,32768;sprites,epr-11660.89,3789744069,65536,32768,1,0,32768;sprites,epr-11659.88,678195846,98304,327' +
      '68,1,0,32768;color,pr11656.20,1678196971,0,256,1,0,256;color,pr11655.14,2697198199,256,256,1,0,256;color,pr11654.8,3127001861,512,256,1,0,256;lookup,pr5317.28,1686327480,0,256,1,0,256',
    'ufosensib|ufosensi|8|0|Ufo Senshi Yohko Chan (bootleg, not encrypted)|ufosensib||393216,141,255,0,0|maincpu,262144;sound,65536;tiles,98304;sprites,131072;color,768;lookup,256|maincpu,k1-08.i' +
      'c18.3-4s,1797065045,131072,32768,1,0,65536;maincpu,k1-08.ic18.3-4s,1797065045,0,32768,1,32768,65536;maincpu,k1-09.ic19.4s,4233378598,196608,32768,1,0,65536;maincpu,k1-09.ic19.4s,4233378598,6' +
      '5536,32768,1,32768,65536;maincpu,k1-10.ic20.4-5s,1805835383,229376,32768,1,0,65536;maincpu,k1-10.ic20.4-5s,1805835383,98304,32768,1,32768,65536;sound,epr-11667.126,285977513,0,32768,1,0,3276' +
      '8;tiles,epr-11664.4,454804437,0,32768,1,0,32768;tiles,epr-11665.5,911808330,32768,32768,1,0,32768;tiles,epr-11666.6,2581383059,65536,32768,1,0,32768;sprites,epr-11658.87,995762423,0,32768,1,' +
      '0,32768;sprites,epr-11657.86,17793449,32768,32768,1,0,32768;sprites,epr-11660.89,3789744069,65536,32768,1,0,32768;sprites,epr-11659.88,678195846,98304,32768,1,0,32768;color,pr11656.20,167819' +
      '6971,0,256,1,0,256;color,pr11655.14,2697198199,256,256,1,0,256;color,pr11654.8,3127001861,512,256,1,0,256;lookup,pr5317.28,1686327480,0,256,1,0,256',
    'bakubaku|stvbios|9|0|Baku Baku Animal (J 950407 V1.000)|stv||120,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr17969.13,3202557925,1,1048576,2,0,1048576;maincpu,fpr17969.13,3202557925,2' +
      '097152,1048576,1,0,1048576;maincpu,fpr17969.13,3202557925,3145728,1048576,1,0,1048576;maincpu,mpr17970.2,3159191441,4194304,4194304,1,0,4194304;maincpu,mpr17971.3,3347096499,8388608,4194304,' +
      '1,0,4194304;maincpu,mpr17972.4,2401861978,12582912,4194304,1,0,4194304;maincpu,mpr17973.5,1601048203,16777216,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'colmns97|stvbios|9|0|Columns ''97 (JET 961209 V1.000)|stv||24,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr19553.13,3573246558,1,1048576,2,0,1048576;maincpu,fpr19553.13,3573246558,20971' +
      '52,1048576,1,0,1048576;maincpu,fpr19553.13,3573246558,3145728,1048576,1,0,1048576;maincpu,mpr19554.2,1514060972,4194304,4194304,1,0,4194304;maincpu,mpr19555.3,1962337976,8388608,4194304,1,0,' +
      '4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'cotton2|stvbios|9|0|Cotton 2 (JUET 970902 V1.000)|stv||255,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr20122.7,3591829386,2097152,2097152,1,0,2097152;maincpu,mpr20117.2,2302039786,419' +
      '4304,4194304,1,0,4194304;maincpu,mpr20118.3,459939148,8388608,4194304,1,0,4194304;maincpu,mpr20119.4,1517741867,12582912,4194304,1,0,4194304;maincpu,mpr20120.5,1897127291,16777216,4194304,1,' +
      '0,4194304;maincpu,mpr20121.6,2358236449,20971520,4194304,1,0,4194304;maincpu,mpr20116.1,3540713845,25165824,4194304,1,0,4194304;maincpu,mpr20123.8,905033887,29360128,4194304,1,0,4194304;bios' +
      ',epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'cottonbm|stvbios|9|0|Cotton Boomerang (JUET 980709 V1.000)|stv||127,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr21075.7,537614522,2097152,2097152,1,0,2097152;maincpu,mpr21070.2,145547' +
      '2413,4194304,4194304,1,0,4194304;maincpu,mpr21071.3,733056498,8388608,4194304,1,0,4194304;maincpu,mpr21072.4,2088548727,12582912,4194304,1,0,4194304;maincpu,mpr21073.5,4075136439,16777216,41' +
      '94304,1,0,4194304;maincpu,mpr21074.6,1786673787,20971520,4194304,1,0,4194304;maincpu,mpr21069.1,1781064645,25165824,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'danchiq|stvbios|9|0|Danchi de Quiz: Okusan Yontaku Desuyo! (J 001128 V1.200)|stv||1023,64,103,0,0|maincpu,50331648;bios,524288|maincpu,ic22,3793141704,2097152,2097152,1,0,2097152;maincpu,ic2' +
      '4,3109725612,4194304,2097152,1,0,2097152;maincpu,ic26,3748576584,6291456,2097152,1,0,2097152;maincpu,ic28,3479841654,8388608,2097152,1,0,2097152;maincpu,ic30,191535361,10485760,2097152,1,0,2' +
      '097152;maincpu,ic32,189138165,12582912,2097152,1,0,2097152;maincpu,ic34,1634607354,14680064,2097152,1,0,2097152;maincpu,ic36,1128746504,16777216,2097152,1,0,2097152;maincpu,ic23,3498109809,1' +
      '8874368,2097152,1,0,2097152;maincpu,ic25,2587953637,20971520,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'diehard|stvbios|9|0|Die Hard Arcade (UET 960515 V1.000)|stv||120,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr19119.13,3730591612,1,1048576,2,0,1048576;maincpu,fpr19119.13,3730591612,2' +
      '097152,1048576,1,0,1048576;maincpu,fpr19119.13,3730591612,3145728,1048576,1,0,1048576;maincpu,mpr19115.2,1876978224,4194304,4194304,1,0,4194304;maincpu,mpr19116.3,2946392699,8388608,4194304,' +
      '1,0,4194304;maincpu,mpr19117.4,1951535089,12582912,4194304,1,0,4194304;maincpu,mpr19118.5,748094192,16777216,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'dnmtdeka|diehard|9|0|Dynamite Deka (J 960515 V1.000)|stv||120,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr19114.13,533867103,1,1048576,2,0,1048576;maincpu,fpr19114.13,533867103,209715' +
      '2,1048576,1,0,1048576;maincpu,fpr19114.13,533867103,3145728,1048576,1,0,1048576;maincpu,mpr19115.2,1876978224,4194304,4194304,1,0,4194304;maincpu,mpr19116.3,2946392699,8388608,4194304,1,0,41' +
      '94304;maincpu,mpr19117.4,1951535089,12582912,4194304,1,0,4194304;maincpu,mpr19118.5,748094192,16777216,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'ejihon|stvbios|9|0|Ejihon Tantei Jimusho (J 950613 V1.000)|stv||496,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr18137.13,354068924,1,524288,2,0,524288;maincpu,epr18137.13,354068924,10' +
      '48577,524288,2,0,524288;maincpu,epr18137.13,354068924,2097152,524288,1,0,524288;maincpu,epr18137.13,354068924,3145728,524288,1,0,524288;maincpu,mpr18138.2,4116082761,4194304,4194304,1,0,4194' +
      '304;maincpu,mpr18139.3,4083894392,8388608,4194304,1,0,4194304;maincpu,mpr18140.4,579358880,12582912,4194304,1,0,4194304;maincpu,mpr18141.5,3038703414,16777216,4194304,1,0,4194304;maincpu,mpr' +
      '18142.6,3475346753,20971520,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'fhboxers|stvbios|9|0|Funky Head Boxers (JUETBKAL 951218 V1.000)|stv||1022,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,fr18541a.13,2355208572,1,1048576,2,0,1048576;maincpu,mpr1' +
      '8538.7,2068984005,2097152,2097152,1,0,2097152;maincpu,mpr18533.2,1904344657,4194304,4194304,1,0,4194304;maincpu,mpr18534.3,3363762469,8388608,4194304,1,0,4194304;maincpu,mpr18535.4,245959188' +
      '7,12582912,4194304,1,0,4194304;maincpu,mpr18536.5,1371141710,16777216,4194304,1,0,4194304;maincpu,mpr18537.6,3278173863,20971520,4194304,1,0,4194304;maincpu,mpr18532.1,961709635,25165824,419' +
      '4304,1,0,4194304;maincpu,mpr18539.8,1655935116,29360128,4194304,1,0,4194304;maincpu,mpr18540.9,1277909412,33554432,4194304,1,0,4194304;eeprom,fhboxers.nv,1494210266,0,128,1,0,128;bios,epr-23' +
      '603.ic8,4136152672,0,524288,1,0,524288',
    'findlove|stvbios|9|0|Zenkoku Seifuku Bishoujo Grand Prix Find Love (J 971212 V1.000)|stv||8190,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,epr20424.13,1315043910,1,1048576,2,0' +
      ',1048576;maincpu,mpr20431.7,3932515565,2097152,2097152,1,0,2097152;maincpu,mpr20426.2,2306676551,4194304,4194304,1,0,4194304;maincpu,mpr20427.3,2760418964,8388608,4194304,1,0,4194304;maincpu' +
      ',mpr20428.4,1129558966,12582912,4194304,1,0,4194304;maincpu,mpr20429.5,1331061894,16777216,4194304,1,0,4194304;maincpu,mpr20430.6,3521190265,20971520,4194304,1,0,4194304;maincpu,mpr20425.1,1' +
      '743848644,25165824,4194304,1,0,4194304;maincpu,mpr20432.8,2046615245,29360128,4194304,1,0,4194304;maincpu,mpr20433.9,2183700265,33554432,4194304,1,0,4194304;maincpu,mpr20434.10,2244561660,37' +
      '748736,4194304,1,0,4194304;maincpu,mpr20435.11,641347144,41943040,4194304,1,0,4194304;maincpu,mpr20436.12,3816963913,46137344,4194304,1,0,4194304;eeprom,findlove.nv,3744442870,0,128,1,0,128;' +
      'bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'gaxeduel|stvbios|9|0|Golden Axe - The Duel (JUETL 950117 V1.000)|stv6b||1008,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr17766.13,2822753634,1,524288,2,0,524288;maincpu,epr17766.13,28' +
      '22753634,1048577,524288,2,0,524288;maincpu,epr17766.13,2822753634,2097152,524288,1,0,524288;maincpu,epr17766.13,2822753634,3145728,524288,1,0,524288;maincpu,mpr17768.2,3598748285,4194304,419' +
      '4304,1,0,4194304;maincpu,mpr17769.3,879877429,8388608,4194304,1,0,4194304;maincpu,mpr17770.4,110594560,12582912,4194304,1,0,4194304;maincpu,mpr17771.5,2929912379,16777216,4194304,1,0,4194304' +
      ';maincpu,mpr17772.6,3017543285,20971520,4194304,1,0,4194304;maincpu,mpr17767.1,2611079089,25165824,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'grdforce|stvbios|9|0|Guardian Force (JUET 980318 V0.105)|stv||63,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr20844.7,675181959,2097152,2097152,1,0,2097152;maincpu,mpr20839.2,420775880' +
      '8,4194304,4194304,1,0,4194304;maincpu,mpr20840.3,4261501158,8388608,4194304,1,0,4194304;maincpu,mpr20841.4,3631925363,12582912,4194304,1,0,4194304;maincpu,mpr20842.5,3136013574,16777216,4194' +
      '304,1,0,4194304;maincpu,mpr20843.6,641616332,20971520,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'groovef|stvbios|9|0|Groove on Fight - Gouketsuji Ichizoku 3 (J 970416 V1.001)|stv6b||511,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr19820.7,3913041171,2097152,1048576,1,0,1048576;mai' +
      'ncpu,mpr19815.2,463148262,4194304,4194304,1,0,4194304;maincpu,mpr19816.3,2213901084,8388608,4194304,1,0,4194304;maincpu,mpr19817.4,1381750471,12582912,4194304,1,0,4194304;maincpu,mpr19818.5,' +
      '1718762408,16777216,4194304,1,0,4194304;maincpu,mpr19819.6,4002174452,20971520,4194304,1,0,4194304;maincpu,mpr19814.1,2401298935,25165824,4194304,1,0,4194304;maincpu,mpr19821.8,4137318118,29' +
      '360128,4194304,1,0,4194304;maincpu,mpr19822.9,1586252639,33554432,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'hanagumi|stvbios|9|0|Sakura Taisen - Hanagumi Taisen Columns (J 971007 V1.010)|stv||4095,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr20143.7,2080127184,2097152,1048576,1,0,1048576;mai' +
      'ncpu,mpr20138.2,4258205766,4194304,4194304,1,0,4194304;maincpu,mpr20139.3,2130788581,8388608,4194304,1,0,4194304;maincpu,mpr20140.4,799029330,12582912,4194304,1,0,4194304;maincpu,mpr20141.5,' +
      '1171706395,16777216,4194304,1,0,4194304;maincpu,mpr20142.6,3817169388,20971520,4194304,1,0,4194304;maincpu,mpr20137.1,404563592,25165824,4194304,1,0,4194304;maincpu,mpr20144.8,593183734,2936' +
      '0128,4194304,1,0,4194304;maincpu,mpr20145.9,2930427809,33554432,4194304,1,0,4194304;maincpu,mpr20146.10,968538530,37748736,4194304,1,0,4194304;maincpu,mpr20147.11,692763031,41943040,4194304,' +
      '1,0,4194304;maincpu,mpr20148.12,1396165808,46137344,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'introdon|stvbios|9|0|Karaoke Quiz Intro Don Don! (J 960213 V1.000)|stv||1020,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr18937.13,524343142,1,524288,2,0,524288;maincpu,epr18937.13,524' +
      '343142,1048577,524288,2,0,524288;maincpu,mpr18944.7,4160183525,2097152,1048576,1,0,1048576;maincpu,mpr18944.7,4160183525,3145728,1048576,1,0,1048576;maincpu,mpr18939.2,4019562214,4194304,419' +
      '4304,1,0,4194304;maincpu,mpr18940.3,3401233613,8388608,4194304,1,0,4194304;maincpu,mpr18941.4,4104337952,12582912,4194304,1,0,4194304;maincpu,mpr18942.5,2379260998,16777216,4194304,1,0,41943' +
      '04;maincpu,mpr18943.6,3631229598,20971520,4194304,1,0,4194304;maincpu,mpr18938.1,1477364611,25165824,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'maruchan|stvbios|9|0|Maru-Chan de Goo! (J 971216 V1.000)|stv||2040,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr20416.13,2347767661,1,1048576,2,0,1048576;maincpu,epr20416.13,2347767661' +
      ',2097152,1048576,1,0,1048576;maincpu,epr20416.13,2347767661,3145728,1048576,1,0,1048576;maincpu,mpr20417.2,1668033032,4194304,4194304,1,0,4194304;maincpu,mpr20418.3,1057857076,8388608,419430' +
      '4,1,0,4194304;maincpu,mpr20419.4,3969292309,12582912,4194304,1,0,4194304;maincpu,mpr20420.5,4069534856,16777216,4194304,1,0,4194304;maincpu,mpr20421.6,3440068476,20971520,4194304,1,0,4194304' +
      ';maincpu,mpr20422.1,1714638921,25165824,4194304,1,0,4194304;maincpu,mpr20423.8,735402034,29360128,4194304,1,0,4194304;maincpu,mpr20443.9,2328004853,33554432,4194304,1,0,4194304;bios,epr-2360' +
      '3.ic8,4136152672,0,524288,1,0,524288',
    'mausuke|stvbios|9|0|Mausuke no Ojama the World (J 960314 V1.000)|stv||1016,64,103,0,0|maincpu,50331648;bios,524288|maincpu,ic13.bin,3025597645,1,1048576,2,0,1048576;maincpu,ic13.bin,30255976' +
      '45,2097152,1048576,1,0,1048576;maincpu,ic13.bin,3025597645,3145728,1048576,1,0,1048576;maincpu,mcj-00.2,1324010863,4194304,2097152,1,0,2097152;maincpu,mcj-01.3,911886667,8388608,2097152,1,0,' +
      '2097152;maincpu,mcj-02.4,2341357873,12582912,2097152,1,0,2097152;maincpu,mcj-03.5,2417336551,16777216,2097152,1,0,2097152;maincpu,mcj-04.6,2635852526,20971520,2097152,1,0,2097152;maincpu,mcj' +
      '-05.1,2808244866,25165824,2097152,1,0,2097152;maincpu,mcj-06.8,448325902,29360128,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'othellos|stvbios|9|0|Othello Shiyouyo (J 980423 V1.002)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr20967.7,4022360983,2097152,2097152,1,0,2097152;maincpu,mpr20963.2,751104321' +
      ',4194304,4194304,1,0,4194304;maincpu,mpr20964.3,1599920788,8388608,4194304,1,0,4194304;maincpu,mpr20965.4,923029310,12582912,4194304,1,0,4194304;maincpu,mpr20966.5,3108733918,16777216,419430' +
      '4,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pblbeach|stvbios|9|0|Pebble Beach - The Great Shot (JUE 950913 V0.990)|stv||240,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr18852.13,3508802796,1,524288,2,0,524288;maincpu,epr18852.13' +
      ',3508802796,1048577,524288,2,0,524288;maincpu,epr18852.13,3508802796,2097152,524288,1,0,524288;maincpu,epr18852.13,3508802796,3145728,524288,1,0,524288;maincpu,mpr18853.2,3106311319,4194304,' +
      '4194304,1,0,4194304;maincpu,mpr18854.3,823380156,8388608,4194304,1,0,4194304;maincpu,mpr18855.4,3673599244,12582912,4194304,1,0,4194304;maincpu,mpr18856.5,558690084,16777216,4194304,1,0,4194' +
      '304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prikura|stvbios|9|0|Princess Clara Daisakusen (J 960910 V1.000)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr19337.7,1995874291,2097152,2097152,1,0,2097152;maincpu,mpr19333.2,3' +
      '948390054,4194304,4194304,1,0,4194304;maincpu,mpr19334.3,3382155649,8388608,4194304,1,0,4194304;maincpu,mpr19335.4,2650800448,12582912,4194304,1,0,4194304;maincpu,mpr19336.5,593754699,167772' +
      '16,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'puyosun|stvbios|9|0|Puyo Puyo Sun (J 961115 V0.001)|stv||4080,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr19531.13,2894135887,1,524288,2,0,524288;maincpu,epr19531.13,2894135887,104857' +
      '7,524288,2,0,524288;maincpu,epr19531.13,2894135887,2097152,524288,1,0,524288;maincpu,epr19531.13,2894135887,3145728,524288,1,0,524288;maincpu,mpr19533.2,401364154,4194304,4194304,1,0,4194304' +
      ';maincpu,mpr19534.3,2181973889,8388608,4194304,1,0,4194304;maincpu,mpr19535.4,2499469220,12582912,4194304,1,0,4194304;maincpu,mpr19536.5,1466285212,16777216,4194304,1,0,4194304;maincpu,mpr19' +
      '537.6,2339595910,20971520,4194304,1,0,4194304;maincpu,mpr19532.1,2556365981,25165824,4194304,1,0,4194304;maincpu,mpr19538.8,2438623806,29360128,4194304,1,0,4194304;maincpu,mpr19539.9,1923258' +
      '341,33554432,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'sasissu|stvbios|9|0|Taisen Tanto-R Sashissu!! (J 980216 V1.000)|stv||504,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr20542.13,241380789,1,1048576,2,0,1048576;maincpu,epr20542.13,24138' +
      '0789,2097152,1048576,1,0,1048576;maincpu,epr20542.13,241380789,3145728,1048576,1,0,1048576;maincpu,mpr20544.2,1713373022,4194304,4194304,1,0,4194304;maincpu,mpr20545.3,2386180030,8388608,419' +
      '4304,1,0,4194304;maincpu,mpr20546.4,1912735878,12582912,4194304,1,0,4194304;maincpu,mpr20547.5,2204296087,16777216,4194304,1,0,4194304;maincpu,mpr20548.6,3816109273,20971520,4194304,1,0,4194' +
      '304;maincpu,mpr20543.1,526945503,25165824,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'sanjeon|sasissu|9|0|DaeJeon! SanJeon SuJeon (AJTUE 990412 V1.000)|stv||0,64,103,0,0|maincpu,50331648;bios,524288|maincpu,ic11,2595940564,1,2097152,2,0,2097152;maincpu,ic13,4146863379,4194304' +
      ',2097152,1,0,2097152;maincpu,ic14,3168215301,6291456,2097152,1,0,2097152;maincpu,ic15,2359067474,8388608,2097152,1,0,2097152;maincpu,ic16,132191506,10485760,2097152,1,0,2097152;maincpu,ic17,' +
      '1186444100,12582912,2097152,1,0,2097152;maincpu,ic18,3565421793,14680064,2097152,1,0,2097152;maincpu,ic19,869415865,16777216,2097152,1,0,2097152;maincpu,ic20,4174123064,18874368,2097152,1,0,' +
      '2097152;maincpu,ic21,1959704137,20971520,2097152,1,0,2097152;maincpu,ic22,2247299703,23068672,2097152,1,0,2097152;maincpu,ic12,3588999246,25165824,4194304,1,0,4194304;bios,epr-23603.ic8,4136' +
      '152672,0,524288,1,0,524288',
    'seabass|stvbios|9|0|Sea Bass Fishing (JUET 971110 V0.001)|stv||2040,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,seabassf.13,1836857804,1,1048576,2,0,1048576;maincpu,seabassf.1' +
      '3,1836857804,2097152,1048576,1,0,1048576;maincpu,seabassf.13,1836857804,3145728,1048576,1,0,1048576;maincpu,mpr20551.2,2584505816,4194304,4194304,1,0,4194304;maincpu,mpr20552.3,1598468266,83' +
      '88608,4194304,1,0,4194304;maincpu,mpr20553.4,3237521078,12582912,4194304,1,0,4194304;maincpu,mpr20554.5,559923705,16777216,4194304,1,0,4194304;maincpu,mpr20555.6,1062307497,20971520,4194304,' +
      '1,0,4194304;maincpu,mpr20550.1,138288296,25165824,4194304,1,0,4194304;maincpu,mpr20556.8,534187116,29360128,4194304,1,0,4194304;maincpu,mpr20557.9,1016833090,33554432,4194304,1,0,4194304;eep' +
      'rom,seabass.nv,1316751684,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'shanhigw|stvbios|9|0|Shanghai - The Great Wall / Shanghai Triple Threat (JUE 950623 V1.005)|stv||3,64,103,0,0|maincpu,50331648;bios,524288|maincpu,mpr18341.7,3428746822,2097152,2097152,1,0,2' +
      '097152;maincpu,mpr18340.2,2377265682,4194304,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'shienryu|stvbios|9|270|Shienryu (JUET 961226 V1.000)|stv||7,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,mpr19631.7,978000572,2097152,2097152,1,0,2097152;maincpu,mpr19632.2,255' +
      '6407366,4194304,4194304,1,0,4194304;maincpu,mpr19633.3,3807424567,8388608,4194304,1,0,4194304;eeprom,eeprom-shienryu.bin,2564516133,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,5' +
      '24288',
    'sandr|stvbios|9|0|Puzzle & Action: Sand-R (J 951114 V1.000)|stv||2040,64,103,0,0|maincpu,50331648;bios,524288|maincpu,sando-r.13,4267942457,1,1048576,2,0,1048576;maincpu,sando-r.13,426794245' +
      '7,2097152,1048576,1,0,1048576;maincpu,sando-r.13,4267942457,3145728,1048576,1,0,1048576;maincpu,mpr18635.8,1142821736,29360128,4194304,1,0,4194304;maincpu,mpr18635.8,1142821736,4194304,41943' +
      '04,1,0,4194304;maincpu,mpr18636.9,4294040960,33554432,4194304,1,0,4194304;maincpu,mpr18636.9,4294040960,8388608,4194304,1,0,4194304;maincpu,mpr18637.10,2209148175,37748736,4194304,1,0,419430' +
      '4;maincpu,mpr18637.10,2209148175,12582912,4194304,1,0,4194304;maincpu,mpr18638.11,3400225563,41943040,4194304,1,0,4194304;maincpu,mpr18638.11,3400225563,16777216,4194304,1,0,4194304;bios,epr' +
      '-23603.ic8,4136152672,0,524288,1,0,524288',
    'thunt|sandr|9|0|Puzzle & Action: Treasure Hunt (JUET 970901 V2.00E)|stv||60,64,103,0,0|maincpu,50331648;bios,524288|maincpu,th-ic7_2.stv,3303642078,2097152,524288,2,0,524288;maincpu,th-ic7_1' +
      '.stv,324389912,2097153,524288,2,0,524288;maincpu,th-e-2.ic2,1194415764,4194304,4194304,1,0,4194304;maincpu,th-e-3.ic3,3374910276,8388608,4194304,1,0,4194304;maincpu,th-e-4.ic4,3329418251,125' +
      '82912,4194304,1,0,4194304;maincpu,th-e-5.ic5,957659141,16777216,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'thuntk|sandr|9|0|Puzzle & Action: BoMulEul Chajara (JUET 970125 V2.00K)|stv||0,64,103,0,0|maincpu,50331648;bios,524288|maincpu,2.ic13_2,1823353126,2097152,524288,2,0,524288;maincpu,1.ic13_1,' +
      '1174874056,2097153,524288,2,0,524288;maincpu,bom210-10.ic2,4120709159,29360128,4194304,1,0,4194304;maincpu,bom210-10.ic2,4120709159,4194304,4194304,1,0,4194304;maincpu,bom210-11.ic3,11558997' +
      '10,33554432,4194304,1,0,4194304;maincpu,bom210-11.ic3,1155899710,8388608,4194304,1,0,4194304;maincpu,bom210-12.ic4,3735799553,37748736,4194304,1,0,4194304;maincpu,bom210-12.ic4,3735799553,12' +
      '582912,4194304,1,0,4194304;maincpu,bom210-13.ic5,1590566236,41943040,4194304,1,0,4194304;maincpu,bom210-13.ic5,1590566236,16777216,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,' +
      '1,0,524288',
    'smleague|stvbios|9|0|Super Major League (U 960108 V1.000)|stv||496,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr18777.13,2367162470,1,524288,2,0,524288;maincpu,epr18777.13,2367162470,1' +
      '048577,524288,2,0,524288;maincpu,epr18777.13,2367162470,2097152,524288,1,0,524288;maincpu,epr18777.13,2367162470,3145728,524288,1,0,524288;maincpu,mpr18778.8,635514894,29360128,4194304,1,0,4' +
      '194304;maincpu,mpr18779.9,1373829821,33554432,4194304,1,0,4194304;maincpu,mpr18780.10,2362760564,37748736,4194304,1,0,4194304;maincpu,mpr18781.11,334381486,41943040,4194304,1,0,4194304;mainc' +
      'pu,mpr18782.12,2615289610,46137344,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'finlarch|smleague|9|0|Final Arch (J 950714 V1.001)|stv||2040,64,103,0,0|maincpu,50331648;bios,524288|maincpu,finlarch.13,1158019742,1,1048576,2,0,1048576;maincpu,finlarch.13,1158019742,20971' +
      '52,1048576,1,0,1048576;maincpu,finlarch.13,1158019742,3145728,1048576,1,0,1048576;maincpu,mpr18257.2,327147349,4194304,4194304,1,0,4194304;maincpu,mpr18257.2,327147349,20971520,4194304,1,0,4' +
      '194304;maincpu,mpr18258.3,4112106757,8388608,4194304,1,0,4194304;maincpu,mpr18258.3,4112106757,25165824,4194304,1,0,4194304;maincpu,mpr18259.4,1554761589,12582912,4194304,1,0,4194304;maincpu' +
      ',mpr18259.4,1554761589,29360128,4194304,1,0,4194304;maincpu,mpr18260.5,4122550402,16777216,4194304,1,0,4194304;maincpu,mpr18260.5,4122550402,33554432,4194304,1,0,4194304;bios,epr-23603.ic8,4' +
      '136152672,0,524288,1,0,524288',
    'sokyugrt|stvbios|9|0|Soukyugurentai / Terra Diver (JUET 960821 V1.000)|stv||120,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr19188.13,1168277042,1,1048576,2,0,1048576;maincpu,fpr19188.' +
      '13,1168277042,2097152,1048576,1,0,1048576;maincpu,fpr19188.13,1168277042,3145728,1048576,1,0,1048576;maincpu,mpr19189.2,186657342,4194304,4194304,1,0,4194304;maincpu,mpr19190.3,393731800,838' +
      '8608,4194304,1,0,4194304;maincpu,mpr19191.4,3966677115,12582912,4194304,1,0,4194304;maincpu,mpr19192.5,3411298846,16777216,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,5242' +
      '88',
    'suikoenb|stvbios|9|0|Suiko Enbu / Outlaws of the Lost Dynasty (JUETL 950314 V2.001)|stv6b||2040,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr17834.13,1953429126,1,1048576,2,0,1048576;m' +
      'aincpu,fpr17834.13,1953429126,2097152,1048576,1,0,1048576;maincpu,fpr17834.13,1953429126,3145728,1048576,1,0,1048576;maincpu,mpr17836.2,1441358893,4194304,4194304,1,0,4194304;maincpu,mpr1783' +
      '7.3,332523111,8388608,4194304,1,0,4194304;maincpu,mpr17838.4,4192665650,12582912,4194304,1,0,4194304;maincpu,mpr17839.5,455566021,16777216,4194304,1,0,4194304;maincpu,mpr17840.6,265603159,20' +
      '971520,4194304,1,0,4194304;maincpu,mpr17835.1,2012597059,25165824,4194304,1,0,4194304;maincpu,mpr17841.8,4102811644,29360128,4194304,1,0,4194304;maincpu,mpr17842.9,2894982871,33554432,419430' +
      '4,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'vfkids|stvbios|9|0|Virtua Fighter Kids (JUET 960319 V0.000)|stv||4088,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr18914.13,3442832138,1,1048576,2,0,1048576;maincpu,fpr18914.13,3442832' +
      '138,2097152,1048576,1,0,1048576;maincpu,fpr18914.13,3442832138,3145728,1048576,1,0,1048576;maincpu,mpr18916.4,1252933083,12582912,4194304,1,0,4194304;maincpu,mpr18917.5,3992382915,16777216,4' +
      '194304,1,0,4194304;maincpu,mpr18918.6,3551088694,20971520,4194304,1,0,4194304;maincpu,mpr18915.1,164378853,25165824,4194304,1,0,4194304;maincpu,mpr18919.8,1254555870,29360128,4194304,1,0,419' +
      '4304;maincpu,mpr18920.9,17228652,33554432,4194304,1,0,4194304;maincpu,mpr18921.10,3258798509,37748736,4194304,1,0,4194304;maincpu,mpr18922.11,2580589456,41943040,4194304,1,0,4194304;maincpu,' +
      'mpr18923.12,816061161,46137344,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'winterht|stvbios|9|0|Winter Heat (JUET 971012 V1.000)|stv||1016,64,103,0,0|maincpu,50331648;bios,524288|maincpu,fpr20108.13,519687888,1,1048576,2,0,1048576;maincpu,fpr20108.13,519687888,2097' +
      '152,1048576,1,0,1048576;maincpu,fpr20108.13,519687888,3145728,1048576,1,0,1048576;maincpu,mpr20110.2,596572210,4194304,4194304,1,0,4194304;maincpu,mpr20111.3,2963828585,8388608,4194304,1,0,4' +
      '194304;maincpu,mpr20112.4,1000518811,12582912,4194304,1,0,4194304;maincpu,mpr20113.5,2357562177,16777216,4194304,1,0,4194304;maincpu,mpr20114.6,3072558636,20971520,4194304,1,0,4194304;maincp' +
      'u,mpr20109.1,3248952248,25165824,4194304,1,0,4194304;maincpu,mpr20115.8,3707892397,29360128,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'znpwfv|stvbios|9|0|Zen Nippon Pro-Wres Featuring Virtua (J 971123 V1.000)|stv||4088,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr20398.13,1068853771,1,1048576,2,0,1048576;maincpu,epr20' +
      '398.13,1068853771,2097152,1048576,1,0,1048576;maincpu,epr20398.13,1068853771,3145728,1048576,1,0,1048576;maincpu,mpr20400.2,517979653,4194304,4194304,1,0,4194304;maincpu,mpr20401.3,258221906' +
      '3,8388608,4194304,1,0,4194304;maincpu,mpr20402.4,1165142624,12582912,4194304,1,0,4194304;maincpu,mpr20403.5,648601918,16777216,4194304,1,0,4194304;maincpu,mpr20404.6,191899485,20971520,41943' +
      '04,1,0,4194304;maincpu,mpr20399.1,3245910382,25165824,4194304,1,0,4194304;maincpu,mpr20405.8,4113774519,29360128,4194304,1,0,4194304;maincpu,mpr20406.9,3061301621,33554432,4194304,1,0,419430' +
      '4;maincpu,mpr20407.10,1479893072,37748736,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'znpwfvt|znpwfv|9|0|All Japan Pro-Wrestling Featuring Virtua (T 971123 V1.000)|stv||4088,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr20408.13,493026550,1,1048576,2,0,1048576;maincpu,ep' +
      'r20408.13,493026550,2097152,1048576,1,0,1048576;maincpu,epr20408.13,493026550,3145728,1048576,1,0,1048576;maincpu,mpr20400.2,517979653,4194304,4194304,1,0,4194304;maincpu,mpr20401.3,25822190' +
      '63,8388608,4194304,1,0,4194304;maincpu,mpr20402.4,1165142624,12582912,4194304,1,0,4194304;maincpu,mpr20403.5,648601918,16777216,4194304,1,0,4194304;maincpu,mpr20404.6,191899485,20971520,4194' +
      '304,1,0,4194304;maincpu,mpr20399.1,3245910382,25165824,4194304,1,0,4194304;maincpu,mpr20405.8,4113774519,29360128,4194304,1,0,4194304;maincpu,mpr20406.9,3061301621,33554432,4194304,1,0,41943' +
      '04;maincpu,mpr20407.10,1479893072,37748736,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2|stvbios|9|0|Print Club 2 Standard Ver1 (U 970921 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclub2_ic22,3536760295,2097152,2097152,1,0,2097152;maincpu,' +
      'pclub2_ic24,244747309,4194304,2097152,1,0,2097152;maincpu,pclub2_ic26,2874268272,6291456,2097152,1,0,2097152;maincpu,pclub2_ic28,979716906,8388608,2097152,1,0,2097152;maincpu,pclub2_ic30,237' +
      '4600574,10485760,2097152,1,0,2097152;eeprom,pclub2.nv,13693006,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2v3|stvbios|9|0|Print Club 2 Vol. 3 (U 990310 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclub2v3_ic22,4169353130,2097152,2097152,1,0,2097152;maincpu,pcl' +
      'ub2v3_ic24,3045527960,4194304,2097152,1,0,2097152;maincpu,pclub2v3_ic26,3648009453,6291456,2097152,1,0,2097152;maincpu,pclub2v3_ic28,4047639814,8388608,2097152,1,0,2097152;maincpu,pclub2v3_i' +
      'c30,2374600574,10485760,2097152,1,0,2097152;eeprom,pclub2v3.nv,2829243148,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclubpok|stvbios|9|0|Print Club Pokemon B (U 991126 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclubpok_ic22,1219199857,2097152,2097152,1,0,2097152;maincpu,pc' +
      'lubpok_ic24,2568354538,4194304,2097152,1,0,2097152;maincpu,pclubpok_ic26,88789280,6291456,2097152,1,0,2097152;maincpu,pclubpok_ic28,979716906,8388608,2097152,1,0,2097152;maincpu,pclubpok_ic3' +
      '0,2557770735,10485760,2097152,1,0,2097152;eeprom,pclubpok.nv,1269035546,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2fc|stvbios|9|0|Print Club 2 Felix The Cat (Rev. A) (J 970415 V1.100)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclub2fc_ic22,278684069,2097152,2097152,1,0,2097' +
      '152;maincpu,pclub2fc_ic24,214717752,4194304,2097152,1,0,2097152;maincpu,pclub2fc_ic26,2374600574,6291456,2097152,1,0,2097152;maincpu,pclub2fc_ic28,4288037834,8388608,2097152,1,0,2097152;main' +
      'cpu,pclub2fc_ic30,62515919,10485760,2097152,1,0,2097152;eeprom,pclub2fc.nv,3355976486,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2pf|stvbios|9|0|Print Club 2 Puffy (J V1.100)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclb2puf.ic22,2705490674,2097152,2097152,1,0,2097152;maincpu,pclb2puf.ic' +
      '24,1337252980,4194304,2097152,1,0,2097152;maincpu,pclb2puf.ic26,3523985333,6291456,2097152,1,0,2097152;maincpu,pclb2puf.ic28,3664087785,8388608,2097152,1,0,2097152;maincpu,pclb2puf.ic30,3405' +
      '516395,10485760,2097152,1,0,2097152;eeprom,pclub2pf.nv,1148957629,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2mb|stvbios|9|0|Print Club 2 Mr. Bean (J 980325 V1.000)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,ic22.bin,3513156521,2097152,2097152,1,0,2097152;maincpu,ic24.bin,17434967' +
      '98,4194304,2097152,1,0,2097152;maincpu,ic26.bin,100001023,6291456,2097152,1,0,2097152;maincpu,ic28.bin,3086789244,8388608,2097152,1,0,2097152;maincpu,ic30.bin,2112089660,10485760,2097152,1,0' +
      ',2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2pe|stvbios|9|0|Print Club 2 Pepsiman (J 970618 V1.100)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclb2psi_ic22,3400386144,2097152,2097152,1,0,2097152;maincpu,p' +
      'clb2psi_ic24,3974637208,4194304,2097152,1,0,2097152;maincpu,pclb2psi_ic26,3366052661,6291456,2097152,1,0,2097152;maincpu,pclb2psi_ic28,1391498791,8388608,2097152,1,0,2097152;maincpu,pclb2psi' +
      '_ic30,62515919,10485760,2097152,1,0,2097152;eeprom,pclub2pe.nv,1148957629,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2wb|stvbios|9|0|Print Club 2 Warner Bros (J 970228 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclb2wb_ic22,304372711,2097152,2097152,1,0,2097152;maincpu,' +
      'pclb2wb_ic24,3856064798,4194304,2097152,1,0,2097152;maincpu,pclb2wb_ic26,2128635632,6291456,2097152,1,0,2097152;maincpu,pclb2wb_ic28,2664797459,8388608,2097152,1,0,2097152;maincpu,pclb2wb_ic' +
      '30,10536706,10485760,2097152,1,0,2097152;eeprom,pclub2wb.nv,222572268,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclb2elk|stvbios|9|0|Print Club 2 Earth Limited Kobe (Print Club Custom) (J 970808 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclb2elk_ic22,799987754,2097152,' +
      '2097152,1,0,2097152;maincpu,pclb2elk_ic24,2628582267,4194304,2097152,1,0,2097152;maincpu,pclb2elk_ic26,1396316318,6291456,2097152,1,0,2097152;maincpu,pclb2elk_ic28,520917267,8388608,2097152,' +
      '1,0,2097152;maincpu,pclb2elk_ic30,236489612,10485760,2097152,1,0,2097152;eeprom,pclb2elk.nv,1422349903,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pckobe99|stvbios|9|0|Print Club 2 Kobe Luminaire ''99 (Print Club Custom 3) (J 991203 V1.000)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22.bin,1728222955,2097152,2' +
      '097152,1,0,2097152;maincpu,ic24.bin,3256065890,4194304,2097152,1,0,2097152;maincpu,ic26.bin,400814032,6291456,2097152,1,0,2097152;maincpu,ic28.bin,2771360246,8388608,2097152,1,0,2097152;main' +
      'cpu,ic30.bin,4055360469,10485760,2097152,1,0,2097152;maincpu,ic32.bin,1995894698,12582912,2097152,1,0,2097152;maincpu,ic34.bin,2303484921,14680064,2097152,1,0,2097152;maincpu,ic36.bin,126260' +
      '419,16777216,2097152,1,0,2097152;eeprom,eeprom,3689088425,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2bb|stvbios|9|0|Print Club 2 Banpresto Bono Bono (J 970925 V1.000)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,lh28f016sut-10.ic22,1381865104,2097152,2097152,1,0,2097152;mai' +
      'ncpu,lh28f016sut-10.ic24,2346606789,4194304,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic26,3226972449,6291456,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic28,1554514406,8388608,2097152,1,0,' +
      '2097152;maincpu,lh28f016sut-10.ic30,62515919,10485760,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2bu|stvbios|9|0|Print Club 2 Banpresto Ultraman (J 970604 V1.000)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,lh28f016sut-10.ic22,2258466871,2097152,2097152,1,0,2097152;main' +
      'cpu,lh28f016sut-10.ic24,2078117384,4194304,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic26,1082574829,6291456,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic28,1554514406,8388608,2097152,1,0,2' +
      '097152;maincpu,lh28f016sut-10.ic30,62515919,10485760,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2ev|stvbios|9|0|Print Club 2 Evangelion (J 970319 V1.000)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,lh28f016sut-10.ic22,3858766559,2097152,2097152,1,0,2097152;maincpu,lh28' +
      'f016sut-10.ic24,626736338,4194304,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic26,1689012154,6291456,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic28,4288037834,8388608,2097152,1,0,2097152;ma' +
      'incpu,lh28f016sut-10.ic30,62515919,10485760,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2ts|stvbios|9|0|Print Club 2 Tsubuyaki Shiro (J 970708 V1.100)|stv||255,64,103,0,0|maincpu,50331648;bios,524288|maincpu,lh28f016sut-10.ic22,2835280923,2097152,2097152,1,0,2097152;maincp' +
      'u,lh28f016sut-10.ic24,1599409217,4194304,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic26,2993528250,6291456,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic28,1268643174,8388608,2097152,1,0,209' +
      '7152;maincpu,lh28f016sut-10.ic30,62515919,10485760,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic32,876135780,12582912,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic34,2374600574,14680064,2097' +
      '152,1,0,2097152;maincpu,lh28f016sut-10.ic36,2374600574,16777216,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub26w|stvbios|9|0|Print Club 2 Vol. 6 Winter (J 961210 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclbvol6w_ic22,1923756556,2097152,2097152,1,0,2097152;mai' +
      'ncpu,pclbvol6w_ic24,3649270242,4194304,2097152,1,0,2097152;maincpu,pclbvol6w_ic26,3871073189,6291456,2097152,1,0,2097152;maincpu,pclbvol6w_ic28,1009978523,8388608,2097152,1,0,2097152;maincpu' +
      ',pclbvol6w_ic30,1734631568,10485760,2097152,1,0,2097152;eeprom,pclub26w.nv,1150252813,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub26wa|pclub26w|9|0|Print Club 2 Vol. 6 Winter (J 970121 V1.200)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22.bin,2827882877,2097152,2097152,1,0,2097152;maincpu' +
      ',ic24.bin,3649270242,4194304,2097152,1,0,2097152;maincpu,ic26.bin,3493932173,6291456,2097152,1,0,2097152;maincpu,ic28.bin,1009978523,8388608,2097152,1,0,2097152;maincpu,ic30.bin,10536706,104' +
      '85760,2097152,1,0,2097152;eeprom,pclub26w.nv,1150252813,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub27s|stvbios|9|0|Print Club 2 Vol. 7 Spring (J 970313 V1.100)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclub2v7.ic22,1154001703,2097152,2097152,1,0,2097152;main' +
      'cpu,pclub2v7.ic24,612467767,4194304,2097152,1,0,2097152;maincpu,pclub2v7.ic26,124525892,6291456,2097152,1,0,2097152;maincpu,pclub2v7.ic28,4288037834,8388608,2097152,1,0,2097152;maincpu,pclub' +
      '2v7.ic30,62515919,10485760,2097152,1,0,2097152;eeprom,pclub27s.nv,3851186535,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc28su|stvbios|9|0|Print Club 2 Vol. 8 ''97 Summer (J 970616 V1.100)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,u22.bin,3079467298,2097152,2097152,1,0,2097152;maincp' +
      'u,u24.bin,2896190761,4194304,2097152,1,0,2097152;maincpu,u26.bin,1435629282,6291456,2097152,1,0,2097152;maincpu,u28.bin,144279707,8388608,2097152,1,0,2097152;maincpu,u30.bin,62515919,1048576' +
      '0,2097152,1,0,2097152;maincpu,u32.bin,1572992215,12582912,2097152,1,0,2097152;maincpu,u34.bin,35812170,14680064,2097152,1,0,2097152;maincpu,u36.bin,1472400911,16777216,2097152,1,0,2097152;ee' +
      'prom,eeprom,1148957629,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc29au|stvbios|9|0|Print Club 2 Vol. 9 Autumn (J V1.100)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22.bin,3081355172,2097152,2097152,1,0,2097152;maincpu,ic24.bin' +
      ',2448648069,4194304,2097152,1,0,2097152;maincpu,ic26.bin,1276872739,6291456,2097152,1,0,2097152;maincpu,ic28.bin,1498226703,8388608,2097152,1,0,2097152;maincpu,ic30.bin,62515919,10485760,209' +
      '7152,1,0,2097152;maincpu,ic32.bin,1995894698,12582912,2097152,1,0,2097152;maincpu,ic34.bin,2303484921,14680064,2097152,1,0,2097152;maincpu,ic36.bin,1380588622,16777216,2097152,1,0,2097152;ee' +
      'prom,eeprom,1148957629,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc297wi|stvbios|9|0|Print Club 2 ''97 Winter Ver (J 971017 V1.100, set 1)|stv||2047,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,prc297wi_ic22,1486841605,2097152,2097152,1,0,20' +
      '97152;maincpu,prc297wi_ic24,1272383185,4194304,2097152,1,0,2097152;maincpu,prc297wi_ic26,1098782762,6291456,2097152,1,0,2097152;maincpu,prc297wi_ic28,1943689550,8388608,2097152,1,0,2097152;m' +
      'aincpu,prc297wi_ic30,62515919,10485760,2097152,1,0,2097152;maincpu,prc297wi_ic32,541294227,12582912,2097152,1,0,2097152;maincpu,prc297wi_ic34,2520363011,14680064,2097152,1,0,2097152;maincpu,' +
      'prc297wi_ic36,3709556662,16777216,2097152,1,0,2097152;maincpu,prc297wi_ic23,3822702891,18874368,2097152,1,0,2097152;maincpu,prc297wi_ic25,1898152820,20971520,2097152,1,0,2097152;maincpu,prc2' +
      '97wi_ic27,1954916770,23068672,2097152,1,0,2097152;eeprom,eeprom,2611315544,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc297wia|prc297wi|9|0|Print Club 2 ''97 Winter Ver (J 971017 V1.100, set 2)|stv||2047,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclb297w_ic22_alt,535510014,2097152,2097152,1' +
      ',0,2097152;maincpu,prc297wi_ic24,1272383185,4194304,2097152,1,0,2097152;maincpu,prc297wi_ic26,1098782762,6291456,2097152,1,0,2097152;maincpu,prc297wi_ic28,1943689550,8388608,2097152,1,0,2097' +
      '152;maincpu,prc297wi_ic30,62515919,10485760,2097152,1,0,2097152;maincpu,prc297wi_ic32,541294227,12582912,2097152,1,0,2097152;maincpu,prc297wi_ic34,2520363011,14680064,2097152,1,0,2097152;mai' +
      'ncpu,prc297wi_ic36,3709556662,16777216,2097152,1,0,2097152;maincpu,prc297wi_ic23,3822702891,18874368,2097152,1,0,2097152;maincpu,prc297wi_ic25,1898152820,20971520,2097152,1,0,2097152;maincpu' +
      ',prc297wi_ic27,1954916770,23068672,2097152,1,0,2097152;eeprom,eeprom,2611315544,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc298sp|stvbios|9|0|Print Club 2 ''98 Spring Ver (J 971017 V1.100)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,prc298sp_ic22,3406743946,2097152,2097152,1,0,2097152;ma' +
      'incpu,prc298sp_ic24,1683914276,4194304,2097152,1,0,2097152;maincpu,prc298sp_ic26,2637879389,6291456,2097152,1,0,2097152;maincpu,prc298sp_ic28,2273211340,8388608,2097152,1,0,2097152;maincpu,p' +
      'rc298sp_ic30,62515919,10485760,2097152,1,0,2097152;maincpu,prc298sp_ic32,1656817190,12582912,2097152,1,0,2097152;maincpu,prc298sp_ic34,2374600574,14680064,2097152,1,0,2097152;maincpu,prc298s' +
      'p_ic36,2374600574,16777216,2097152,1,0,2097152;eeprom,prc298sp.nv,2721960178,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc298su|stvbios|9|0|Print Club 2 ''98 Summer Ver (J 980603 V1.100)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclb298s_ic22,2535521914,2097152,2097152,1,0,2097152;mai' +
      'ncpu,pclb298s_ic24,939824860,4194304,2097152,1,0,2097152;maincpu,pclb298s_ic26,1113727270,6291456,2097152,1,0,2097152;maincpu,pclb298s_ic28,3225323034,8388608,2097152,1,0,2097152;maincpu,pcl' +
      'b298s_ic30,25447186,10485760,2097152,1,0,2097152;eeprom,prc298su.nv,1803641706,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc298au|stvbios|9|0|Print Club 2 ''98 Autumn Ver (J 980827 V1.000)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,prc298au_ic22,564762062,2097152,2097152,1,0,2097152;mai' +
      'ncpu,prc298au_ic24,2488536889,4194304,2097152,1,0,2097152;maincpu,prc298au_ic26,2334311455,6291456,2097152,1,0,2097152;maincpu,prc298au_ic28,3211316928,8388608,2097152,1,0,2097152;maincpu,pr' +
      'c298au_ic30,2921819142,10485760,2097152,1,0,2097152;maincpu,prc298au_ic32,2751169013,12582912,2097152,1,0,2097152;maincpu,prc298au_ic34,69209545,14680064,2097152,1,0,2097152;maincpu,prc298au' +
      '_ic36,2587953637,16777216,2097152,1,0,2097152;eeprom,prc298au.nv,3024359408,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2sr|stvbios|9|0|Showa Retro Print Club 2 (J 980217 V1.000)|stv||31,64,103,0,0|maincpu,50331648;bios,524288|maincpu,lh28f016sut-10.ic22,2210170339,2097152,2097152,1,0,2097152;maincpu,lh2' +
      '8f016sut-10.ic24,896671492,4194304,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic26,459411576,6291456,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic28,693727484,8388608,2097152,1,0,2097152;mai' +
      'ncpu,lh28f016sut-10.ic30,751151398,10485760,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2lc|stvbios|9|0|Print Club 2 Lamb Chop and Friends (J 990520 V1.000)|stv||255,64,103,0,0|maincpu,50331648;bios,524288|maincpu,lh28f016sut-10.ic22,2825854693,2097152,2097152,1,0,2097152;' +
      'maincpu,lh28f016sut-10.ic24,3244283094,4194304,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic26,1898346789,6291456,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic28,3375336084,8388608,2097152,1' +
      ',0,2097152;maincpu,lh28f016sut-10.ic30,2800436704,10485760,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic32,876135780,12582912,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic34,2374600574,14680' +
      '064,2097152,1,0,2097152;maincpu,lh28f016sut-10.ic36,2374600574,16777216,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'prc2ksu|stvbios|9|0|Print Club 2 2000 Summer (J 000509 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22.bin,1262348255,2097152,2097152,1,0,2097152;maincpu,ic24' +
      '.bin,47860151,4194304,2097152,1,0,2097152;maincpu,ic26.bin,2754729492,6291456,2097152,1,0,2097152;maincpu,ic28.bin,3237716389,8388608,2097152,1,0,2097152;maincpu,ic30.bin,135385316,10485760,' +
      '2097152,1,0,2097152;eeprom,prc2ksu.nv,4001365445,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclubor|stvbios|9|0|Print Club Goukakenran (J 991104 V1.000)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclubor_ic22,2991616759,2097152,2097152,1,0,2097152;maincpu,p' +
      'clubor_ic24,2760260110,4194304,2097152,1,0,2097152;maincpu,pclubor_ic26,2136324855,6291456,2097152,1,0,2097152;maincpu,pclubor_ic28,3405589117,8388608,2097152,1,0,2097152;maincpu,pclubor_ic3' +
      '0,3438737541,10485760,2097152,1,0,2097152;maincpu,pclubor_ic32,1659294177,12582912,2097152,1,0,2097152;maincpu,pclubor_ic34,432918887,14680064,2097152,1,0,2097152;maincpu,pclubor_ic36,258795' +
      '3637,16777216,2097152,1,0,2097152;eeprom,pclubor.nv,987306176,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclubol|stvbios|9|0|Print Club Olive (J 980717 V1.000)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclubol_ic22,1720389705,2097152,2097152,1,0,2097152;maincpu,pclubol' +
      '_ic24,896671492,4194304,2097152,1,0,2097152;maincpu,pclubol_ic26,397659211,6291456,2097152,1,0,2097152;maincpu,pclubol_ic28,2096801072,8388608,2097152,1,0,2097152;maincpu,pclubol_ic30,378938' +
      '7860,10485760,2097152,1,0,2097152;maincpu,pclubol_ic32,4037271255,12582912,2097152,1,0,2097152;maincpu,pclubol_ic34,1403688993,14680064,2097152,1,0,2097152;maincpu,pclubol_ic36,2587953637,16' +
      '777216,2097152,1,0,2097152;eeprom,eeprom,2806303235,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclub2kc|stvbios|9|0|Print Club Kome Kome Club (J 970203 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclub2kc_ic22,2662649815,2097152,2097152,1,0,2097152;mainc' +
      'pu,pclub2kc_ic24,3476766848,4194304,2097152,1,0,2097152;maincpu,pclub2kc_ic26,3688673751,6291456,2097152,1,0,2097152;maincpu,pclub2kc_ic28,1009978523,8388608,2097152,1,0,2097152;maincpu,pclu' +
      'b2kc_ic30,10536706,10485760,2097152,1,0,2097152;eeprom,pclub2kc.nv,105080574,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclubyo|stvbios|9|0|Print Club Yoshimoto V1 (J 970208 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclbyov1.ic22,1989437649,2097152,2097152,1,0,2097152;maincpu,' +
      'pclbyov1.ic24,2992145855,4194304,2097152,1,0,2097152;maincpu,pclbyov1.ic26,3472648575,6291456,2097152,1,0,2097152;maincpu,pclbyov1.ic28,1009978523,8388608,2097152,1,0,2097152;maincpu,pclbyov' +
      '1.ic30,10536706,10485760,2097152,1,0,2097152;eeprom,pclubyo.nv,539091173,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'pclubyo2|stvbios|9|0|Print Club Yoshimoto V2 (J 970422 V1.100)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,pclbyov2.ic22,1905937703,2097152,2097152,1,0,2097152;maincpu' +
      ',pclbyov2.ic24,2030946229,4194304,2097152,1,0,2097152;maincpu,pclbyov2.ic26,313398790,6291456,2097152,1,0,2097152;maincpu,pclbyov2.ic28,4288037834,8388608,2097152,1,0,2097152;maincpu,pclbyov' +
      '2.ic30,62515919,10485760,2097152,1,0,2097152;eeprom,pclubyo2.nv,723953911,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'stress|stvbios|9|0|Stress Busters (J 981020 V1.000)|stv||8184,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr-21300a.ic13,2308801182,1,1048576,2,0,1048576;maincpu,epr-21300a.ic13,2308801' +
      '182,2097152,1048576,1,0,1048576;maincpu,epr-21300a.ic13,2308801182,3145728,1048576,1,0,1048576;maincpu,mpr-21290.ic2,2761763315,4194304,4194304,1,0,4194304;maincpu,mpr-21291.ic3,2488449568,8' +
      '388608,4194304,1,0,4194304;maincpu,mpr-21292.ic4,4127353058,12582912,4194304,1,0,4194304;maincpu,mpr-21293.ic5,2034845408,16777216,4194304,1,0,4194304;maincpu,mpr-21294.ic6,1426604987,209715' +
      '20,4194304,1,0,4194304;maincpu,mpr-21289.ic1,3270413290,25165824,4194304,1,0,4194304;maincpu,mpr-21296.ic8,3089482794,29360128,4194304,1,0,4194304;maincpu,mpr-21297.ic9,1275032681,33554432,4' +
      '194304,1,0,4194304;maincpu,mpr-21298.ic10,1758490948,37748736,4194304,1,0,4194304;maincpu,mpr-21299.ic11,3972342214,41943040,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,52' +
      '4288',
    'nclubv3|stvbios|9|0|Name Club Ver.3 (J 970723 V1.000)|stv||1023,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22,3019935440,2097152,2097152,1,0,2097152;maincpu,ic24,1317619792' +
      ',4194304,2097152,1,0,2097152;maincpu,ic26,1533739583,6291456,2097152,1,0,2097152;maincpu,ic28,3082726147,8388608,2097152,1,0,2097152;maincpu,ic30,2851606633,10485760,2097152,1,0,2097152;main' +
      'cpu,ic32,40930662,12582912,2097152,1,0,2097152;maincpu,ic34,3348956471,14680064,2097152,1,0,2097152;maincpu,ic36,211679382,16777216,2097152,1,0,2097152;maincpu,ic23,3180472361,18874368,20971' +
      '52,1,0,2097152;maincpu,ic25,4152335908,20971520,2097152,1,0,2097152;eeprom,nclubv3.nv,2434968041,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'nclubv4|stvbios|9|0|Name Club Ver.4 (J 971202 V1.000)|stv||1023,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22,2162927593,2097152,2097152,1,0,2097152;maincpu,ic24,1807424268' +
      ',4194304,2097152,1,0,2097152;maincpu,ic26,1397927395,6291456,2097152,1,0,2097152;maincpu,ic28,1156886874,8388608,2097152,1,0,2097152;maincpu,ic30,4232992486,10485760,2097152,1,0,2097152;main' +
      'cpu,ic32,1870814087,12582912,2097152,1,0,2097152;maincpu,ic34,1645300232,14680064,2097152,1,0,2097152;maincpu,ic36,2587953637,16777216,2097152,1,0,2097152;maincpu,ic23,2587953637,18874368,20' +
      '97152,1,0,2097152;maincpu,ic25,2587953637,20971520,2097152,1,0,2097152;eeprom,nclubv4.nv,2130484330,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'nclubdis|stvbios|9|0|Name Club Disney (J 980614 V1.000)|stv||1023,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22,3486903124,2097152,2097152,1,0,2097152;maincpu,ic24,24866004' +
      '27,4194304,2097152,1,0,2097152;maincpu,ic26,2709247290,6291456,2097152,1,0,2097152;maincpu,ic28,2589555711,8388608,2097152,1,0,2097152;maincpu,ic30,1051730166,10485760,2097152,1,0,2097152;ma' +
      'incpu,ic32,2888225653,12582912,2097152,1,0,2097152;maincpu,ic34,3780627865,14680064,2097152,1,0,2097152;maincpu,ic36,2587953637,16777216,2097152,1,0,2097152;maincpu,ic23,2587953637,18874368,' +
      '2097152,1,0,2097152;maincpu,ic25,2587953637,20971520,2097152,1,0,2097152;eeprom,nclubdis.nv,2130484330,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'vfremix|stvbios|9|0|Virtua Fighter Remix (JUETBKAL 950428 V1.000)|stv||1008,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr17944.13,855949685,1,524288,2,0,524288;maincpu,epr17944.13,8559' +
      '49685,1048577,524288,2,0,524288;maincpu,epr17944.13,855949685,2097152,524288,1,0,524288;maincpu,epr17944.13,855949685,3145728,524288,1,0,524288;maincpu,mpr17946.2,1286751735,4194304,4194304,' +
      '1,0,4194304;maincpu,mpr17947.3,4277447163,8388608,4194304,1,0,4194304;maincpu,mpr17948.4,1043014938,12582912,4194304,1,0,4194304;maincpu,mpr17949.5,3001870885,16777216,4194304,1,0,4194304;ma' +
      'incpu,mpr17950.6,1528797213,20971520,4194304,1,0,4194304;maincpu,mpr17945.1,65921416,25165824,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'yattrmnp|stvbios|9|0|Yatterman Plus (J 981006 V1.000)|stv||4095,64,103,0,0|maincpu,50331648;bios,524288|maincpu,epr-21122.ic13,1240821298,0,524288,1,0,524288;maincpu,mpr-21125.ic02,108985986' +
      '5,4194304,4194304,1,0,4194304;maincpu,mpr-21130.ic03,2227916444,8388608,4194304,1,0,4194304;maincpu,mpr-21126.ic04,906581577,12582912,4194304,1,0,4194304;maincpu,mpr-21131.ic05,2982699224,16' +
      '777216,4194304,1,0,4194304;maincpu,mpr-21127.ic06,4116251095,20971520,4194304,1,0,4194304;maincpu,mpr-21132.ic07,2157648654,25165824,4194304,1,0,4194304;maincpu,mpr-21128.ic08,3269654318,293' +
      '60128,4194304,1,0,4194304;maincpu,mpr-21133.ic09,767695190,33554432,4194304,1,0,4194304;maincpu,mpr-21129.ic10,2575132605,37748736,4194304,1,0,4194304;maincpu,mpr-21124.ic11,284193708,419430' +
      '40,4194304,1,0,4194304;maincpu,mpr-21123.ic12,1226543462,46137344,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'choroqhr|stvbios|9|0|Choro Q Hyper Racing 5 (J 981230 V1.000)|stv||255,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22.bin,583370512,2097152,2097152,1,0,2097152;maincpu,ic24.' +
      'bin,163094868,4194304,2097152,1,0,2097152;maincpu,ic26.bin,325887465,6291456,2097152,1,0,2097152;maincpu,ic28.bin,1016370531,8388608,2097152,1,0,2097152;maincpu,ic30.bin,2123564941,10485760,' +
      '2097152,1,0,2097152;maincpu,ic32.bin,2261634008,12582912,2097152,1,0,2097152;maincpu,ic34.bin,3190739104,14680064,2097152,1,0,2097152;maincpu,ic36.bin,2587953637,16777216,2097152,1,0,2097152' +
      ';eeprom,choroqhr.nv,1854505311,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'tsuribor|stvbios|9|0|Tsuribori Taikai (JAE 980605 V1.000)|stv||63,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,lh28f016sut.ic22,4052182181,2097152,2097152,1,0,2097152;maincpu,l' +
      'h28f016sut.ic24,1199640572,4194304,2097152,1,0,2097152;maincpu,lh28f016sut.ic26,3546954572,6291456,2097152,1,0,2097152;maincpu,lh28f016sut.ic28,874493966,8388608,2097152,1,0,2097152;maincpu,' +
      'lh28f016sut.ic30,62515919,10485760,2097152,1,0,2097152;eeprom,tsuribor.nv,1204288110,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'chalgolf|stvbios|9|0|Challenge Golf (J 990326 V1.000)|stv||31,64,103,0,0|maincpu,50331648;eeprom,128;bios,524288|maincpu,ic22.bin,495483596,2097152,2097152,1,0,2097152;maincpu,ic24.bin,16201' +
      '76520,4194304,2097152,1,0,2097152;maincpu,ic26.bin,2951974230,6291456,2097152,1,0,2097152;maincpu,ic28.bin,1461504218,8388608,2097152,1,0,2097152;maincpu,ic30.bin,2793319344,10485760,2097152' +
      ',1,0,2097152;eeprom,chalgolf.nv,1854505311,0,128,1,0,128;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'sackids|stvbios|9|0|Soreyuke Anpanman Crayon Kids (J 001026 V1.000)|stv||255,64,103,0,0|maincpu,50331648;bios,524288|maincpu,ic22.bin,1302141040,2097152,2097152,1,0,2097152;maincpu,ic24.bin,' +
      '972858341,4194304,2097152,1,0,2097152;maincpu,ic26.bin,4086069686,6291456,2097152,1,0,2097152;maincpu,ic28.bin,1674616636,8388608,2097152,1,0,2097152;maincpu,ic30.bin,4170715578,10485760,209' +
      '7152,1,0,2097152;maincpu,ic32.bin,498516587,12582912,2097152,1,0,2097152;maincpu,ic34.bin,255206088,14680064,2097152,1,0,2097152;maincpu,ic36.bin,2587953637,16777216,2097152,1,0,2097152;bios' +
      ',epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'dfeverg|stvbios|9|0|Dancing Fever Gold (J 000821 V2.001)|stv||2047,64,103,0,0|maincpu,50331648;bios,524288|maincpu,13,3973557323,0,524288,1,0,524288;maincpu,1,3610187328,4194304,4194304,1,0,' +
      '4194304;maincpu,2,3270029029,8388608,4194304,1,0,4194304;maincpu,3,3411748676,12582912,4194304,1,0,4194304;maincpu,4,2127190450,16777216,4194304,1,0,4194304;maincpu,5,3276082987,20971520,419' +
      '4304,1,0,4194304;maincpu,6,449150677,25165824,4194304,1,0,4194304;maincpu,8,2898759440,29360128,4194304,1,0,4194304;maincpu,9,1341897357,33554432,4194304,1,0,4194304;maincpu,10,1261061015,37' +
      '748736,4194304,1,0,4194304;maincpu,11,1485273881,41943040,4194304,1,0,4194304;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288',
    'slotbatt|stvbios|9|0|Slot Battler (J 020703 V1.000)|stv||63,64,103,0,0|maincpu,50331648;bios,524288|maincpu,ic22,183122732,2097152,2097152,1,0,2097152;maincpu,ic24,1680404239,4194304,2097152' +
      ',1,0,2097152;maincpu,ic26,2587953637,6291456,2097152,1,0,2097152;maincpu,ic28,2587953637,8388608,2097152,1,0,2097152;maincpu,ic30,2587953637,10485760,2097152,1,0,2097152;maincpu,ic32,2587953' +
      '637,12582912,2097152,1,0,2097152;bios,epr-23603.ic8,4136152672,0,524288,1,0,524288'
  );
