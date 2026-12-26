/* NTM1 Bytecode VM — JavaScript port of tools/ntm_preview.py (MiOS 1.7.0 semantics).
 * Executes a real .ntm package: parses header/palette/sprites/fonts/strings/programs,
 * runs the bytecode per frame, draws through a small Gfx interface.
 * Browser: CanvasGfx (Canvas 2D). Node: RecordingGfx for headless equivalence tests.
 */
'use strict';

/* ---------------- constants (mirror ntm_sdk.py) ---------------- */
const NTM = {
  MAGIC: 0x314D544E, CANVAS_W: 854, CANVAS_H: 480, VM_FUEL: 16384, BOOT_MAX_SEC: 2.80,
  FLAG_HAS_BOOT: 1, FLAG_LEFT_MENU: 2, FLAG_HAS_CHARGE: 128, FLAG_HAS_POPUP: 1024, FLAG_CUSTOM_TOPBAR: 2048,
  FLAG_CUSTOM_VOLUME: 4096,
  FONT_FLAG_SCANLINE: 1, FONT_FLAG_RLE: 2,
  SPR_FMT_A8_RAW: 0, SPR_FMT_A8_RLE: 2,
  PROG_BOOT: 0, PROG_COCKPIT: 1, PROG_LEFT_MENU: 2, PROG_MODAL_PWR: 3, PROG_MODAL_MUSIC: 4,
  PROG_MODAL_TRIP: 5, PROG_MODAL_MSG: 6, PROG_MODAL_NAVI: 7, PROG_CHARGE: 8, PROG_MODAL_SET: 9, PROG_POPUP: 10,
  NR_DT: 0, NR_TIME_S: 1, NR_SPEED: 2, NR_POWER_W: 3, NR_PEAK_PWR_W: 4, NR_BAT_PCT: 5,
  NR_RANGE_KM: 6, NR_NOS_PCT: 7, NR_GEAR_ID: 8, NR_READY: 9, NR_NITRO_ACT: 10,
  NR_F_TP_BAR: 11, NR_R_TP_BAR: 12, NR_F_TP_TEMP: 13, NR_R_TP_TEMP: 14, NR_AMB_TEMP: 15,
  NR_ODO_KM: 16, NR_TRIP_KM: 17, NR_TRIP_SEC: 18, NR_AVG_KMH: 19, NR_MAX_KMH: 20,
  NR_HOUR: 21, NR_MIN: 22, NR_BT_CONN: 23, NR_MUSIC_CONN: 24, NR_MUSIC_PLAY: 25,
  NR_MUSIC_PROG: 26, NR_MUSIC_DUR: 27, NR_MUSIC_RATIO: 28, NR_DOCK_CURSOR: 29,
  NR_MENU_POP_T: 30, NR_CARD_ANIM: 31, NR_SHUTTER_CY: 32, NR_BEAM_ON: 33,
  NR_SIGNAL_LVL: 34, NR_TURN_L: 35, NR_TURN_R: 36, NR_BOOT_ACTIVE: 37, NR_BOOT_TIME: 38,
  NR_CUR_DOCK_BTN: 39, NR_HAS_HW_NOS: 40, NR_HAZARD: 41, NR_CHARGING: 42,
  NR_CHARGE_FULL: 43, NR_CHARGE_TIME: 44, NR_CHARGE_REM_MIN: 45, NR_BAT1_PCT: 46,
  NR_BAT2_PCT: 47, NR_IN_BASE: 48,
  MATH_EXT_REG: 11,
  HOST_BODY_NAVI_ICON: 2, HOST_BODY_TB_ICON: 11,
};
/* opcodes 0..45 */
const OP = { RET:0, SET_IMM:1, MOV:2, ADD:3, SUB:4, MUL:5, DIV_SAFE:6, CLAMP:7, LERP:8, SIN:9,
  APPROACH:10, STATE_LOAD:11, STATE_STORE:12, CMP_SKIP:13, JMP:14, ARG_F:15, ARG_R:16,
  CLEAR:17, SHUTTER_CLIP:18, RECT_FILL:19, RECT_STROKE:20, CHAMFER_PANEL:21, DIAG_BAR:22,
  HEX_CELL:23, HEX_GRID:24, HAZARD_TAPE:25, SEG_BAR:26, SLANT_SPEED:27, SINE_SCOPE:28,
  PWR_CURVE:29, ALBUM_OR_KANJI:30, A8_TEXT:31, A8_FMT:32, HOST_DYN_TEXT:33, SPRITE:34,
  TRANSFORM:35, HOST_MODAL_BODY:36, CLIP_RECT:37, LINE:38, ARC:39, POLY:40, PATH:41,
  SPRITE_ROT:42, GLOW_GRAD:43, MATH_EX:44, CALL:45 };
const EXT = { MSG_COUNT:100, MSG_SEL:101, MSG_VISIBLE_MASK:102, MSG_SEL_KIND:103, MSG_SEL_LEVEL:104,
  MSG_KIND_BASE:110, MSG_LEVEL_BASE:115, NAVI_ACTIVE:120, NAVI_VIDEO_BG:121, NAVI_ICON:122,
  NAVI_GROUP:123, NAVI_STEP_M:124, NAVI_REM_M:125, NAVI_REM_S:126, NAVI_REM_MIN:127,
  NAVI_LIGHTS:128, MUSIC_HAS_LYRIC:129, POPUP_ACTIVE:130, POPUP_MIX:131, POPUP_LEVEL:132,
  POPUP_SRC:133, POPUP_ID:134, POPUP_LINES:135, VOLUME_PCT:136, VOLUME_TRIG:137, VOLUME_DIR:138, SET_CAT:140, SET_ROW:141, SET_ROW_IN_CAT:142,
  SET_FOCUS:143, SET_EDIT:144, SET_CAT_FIRST:145, SET_CAT_COUNT:146, SET_SCROLL_Y:147,
  SET_SCROLL_RATIO:148, SET_FOCUS_ANIM:149, SET_NAV_ANIM:150, SET_ROW_ANIM:151, SET_SEG_ANIM:152,
  SET_PAGE_TRANS:153, SET_THEME_IDX:154, SET_THEME_CNT:155, SYS_ZERO_RAM:160, SYS_FPS:161,
  SYS_RENDER_MS:162, SYS_ROTATE_MS:163, SYS_TCS_ON:164, SYS_ABS_ON:165, CAST_PHASE:166,
  CAST_ERR:167, CAST_HINT:168, CAST_FIRST_MS:169, CAST_LOSS:175, IND_BEAM_MODE:180,
  IND_POS_LIGHT:181, IND_CRUISE:182, IND_ABS_MODE:183, IND_SIDE_STAND:184, IND_HEAD_LOCK:185,
  IND_TP_ERR:186, IND_OBD_FAULT:187, IND_HEATED_GRIP:188, IND_ABS_STATE:189,
  BAT_VOLT_V:190, BAT_VOLT_MV:191, AUX_VOLT_V:192, AUX_VOLT_MV:193,
  IND_AUTO_LIGHT:194, IND_BLE_CONN:195, IND_GPS_BARS:196, IND_WEATHER_VALID:197, REVERSE_STATE:198, GEAR_RAW:199, SET_ROW_KIND_BASE:200,
  SET_ROW_VAL_BASE:220, SET_ROW_NOPT_BASE:240, SET_ROW_ANIM_BASE:260,
  WEATHER_TYPE:280, WEATHER_FLAG:281, WEATHER_T282:282, WEATHER_T283:283, WEATHER_WARN:284,
  CALL_STATE:285, CALL_ELAPSED_S:286, BAT_CURR_A:287, BAT_CURR_MA:288, BAT_LIVE_VALID:289,
  AVG_WH_KM:290, AVG_WH_KM_ALT:291, KEY_EVENT_292:292, KEY_EVENT_293:293,
  KEY_EVENT_294:294, KEY_EVENT_295:295, KEY_EVENT_296:296 };
const DYN = { MUSIC_TITLE:0, MUSIC_ARTIST:1, NAVI_ROAD:2, MUSIC_LYRIC_CUR:3, MUSIC_LYRIC_PREV:4,
  NAVI_ACTION:5, NAVI_STEP_DIST:6, NAVI_REM_DIST:7, NAVI_REM_TIME:8, MSG_TITLE:10, MSG_BODY:11,
  SMSG_RAW:12, POPUP_TITLE:13, POPUP_BODY:14, POPUP_LINE1:15, POPUP_LINE2:16, SET_CAT_TITLE:20, SET_ROW_TITLE:21, SET_ROW_DESC:22, SET_ROW_VAL:23,
  SET_ROW_OPT:24, SYS_SN:25, SYS_FW_VER:26, CAST_STATUS:27, CAST_DETAIL:28, SYS_SUMMARY:29 };
const FMT = { INT:0, DEC1:1, PCT_INT:2, PCT_1DEC:3, TIME_HM:4, TIME_MS:5, ODO8_ACTIVE:6,
  SIGNED_1DEC:7, INT_2:8, KM:9, KW:10, BAR:11, DEGC:12, DEC1_KM:13, KMH_INT:14,
  PEAK_KW:15, ODO_DIM:16, ODO_MAIN:17, KW_NUM:18, ODO8_NUM:19, SYNC_PCT:20, DEC2:21 };

/* ---------------- utils ---------------- */
function cl(x, lo, hi) { lo = (lo === undefined ? 0 : lo); hi = (hi === undefined ? 1 : hi);
  if (!isFinite(x)) return lo; return x < lo ? lo : (x > hi ? hi : x); }
function fmod1(x) { let f = x - Math.trunc(x); if (f < 0) f += 1; return f; }
function fmtCallElapsed(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  return String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
}
function mixRgba(c1, c2, t) { t = cl(t);
  return [Math.round(c1[0] + (c2[0] - c1[0]) * t), Math.round(c1[1] + (c2[1] - c1[1]) * t),
          Math.round(c1[2] + (c2[2] - c1[2]) * t), Math.round(c1[3] + (c2[3] - c1[3]) * t)]; }
function rgbaCss(c) { return 'rgba(' + c[0] + ',' + c[1] + ',' + c[2] + ',' + (c[3] / 255) + ')'; }

function decodeA8Rle(rle, expected) {
  const out = new Uint8Array(expected); let pos = 0, n = 0;
  while (pos < rle.length) {
    const tag = rle[pos++];
    if (tag < 0x80) { const run = tag + 1; n += run; }
    else if (tag < 0xC0) { const run = (tag & 0x3F) + 1; out.fill(255, n, n + run); n += run; }
    else { const run = (tag & 0x3F) + 1; out.set(rle.subarray(pos, pos + run), n); n += run; pos += run; }
  }
  if (n !== expected) throw new Error('RLE pixel count mismatch ' + n + ' != ' + expected);
  return out;
}

const TB_ICON_RLE_B64 = [
  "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",
  "8PDw8PDw8PDw8HADMAMwA/BADwkQAg8IEAMPB/AwCA8CEAgPARALDgHwIAIPBhAFDwQQBg8D8CAEDwQQBg8EEAcPAzAB0B0QAR0QAg0MIAELHwigBg8GEAgPBBAJDwIgCQ8OHwhgFwAMCwACAA0KAAIADgkABxsPDgIDDwxQCA8JAA0JAAQADgkAAwAPCAANLwgAAg8NUAsPBAAIDgIQCw4CEAsOEhQCEAIPDVANDwIAAg0MEAIOChADDwoAAzACDw1QDQ8CCAECBgAHAAIEAAYABQMADQggAg8NUA0PEgEQAQQBEAEEIAEEASACDw1QDQ8CAeIwAg8NUA0PAgvvByACDw1QDQ8CBOYCIAIPDVANDwLwMAIPDVAJ/y8NBgACDw1QAgn9HQ8OAAMPDPCQCw8cDwnwkAINHwsC8LAEA/Dw8PDw8PDw8PBA",
  "8PDw8PDw8PCQsfAQAwfIA/DoB+ABGAORAxgB0AEYAZABGAHQARgBkAEYAdABGAGQARgB0AEYAZABGAHQARgBkAEYAdABGAGQARgB0AEYAZABGAHQARgBkAEYAdABGAGQARgB0AEYAZABGAHQARgBkAEYAdABGAGQARgB0AEYA5EDGAHQAfgB0AH4AdABWAMRA1gB0AFYAxEDWAHgB+jwA8gHA/AQsfDw8PDw8PDwkA==",
  "8PDw8PDwoAPw0AkPDQLwsAsvB/CgCz8NAvCACw8bLwfwAAQFQAsPCQAHDh8NAtABHwgBIAsPCRACCR8O0AENHw0CEAsPCRABCx8M4AEJHw4HAAsPCQACDR8JAfAABw4fCAwPCQMNHwjwMAINPw0OHwfwUAEITw4EcAUOCNAHLw4DgAgfDAKgAQs/DQJwCC8NAYACDS8OLwdgCD8BcAMNPwkHDh8JAUAIDw0FBHAGDh8HCw8JAAINHw0CMAgPDYAHHw4EAAsPCRABCR8OAAUYCQ8NcAcfDQIQCw8JAAEHDi8MTw1gAh8MAiALDwkEDR8OCAofDS8NcAcIATALDw4vCxIfCAACDg8N4AsvDQUQBB8DEAoPDOAKHwgBIAEfCAAEDQ8J4AIJA1AKXwLwcAEJLw4G8KAEFgHw8PDw8PBg",
  "8PDw8PDw8AABAvDQDR8LBgLwgAENTwjwkAIECA0fCQHQAwkCoAgfC8ADDg8NAkARMAYfB6ACDS8NAjANDw0GIAgPDgGQCQ8NBA0PDQIQAQ0vCRABDg8IgAIfBgACDQ8NAiADCB8HEAgPC4AIDw0gAg0PDQIwCA8NEAQPDoAMDwcwAg0PDQIgAh8BAAIfAnAfBEACDQ8NAhABHRABHXACHwJQAg0PDQIgATABcAIfAmACDQ8NAvAAHwNwAg0PDQLwDA8HgAINDw0C4AgPC5ACDQ8NAtADHwSQAg0PDQLQCQ8NApACDQ8NAsABDQ8NApAEHwnQAw4PDQZwBA0PDgPgAw0fDQcEEgMHCx8NA/AAAgmfCQHwMAIIDA8OHwwIA/CQEvDw8PDw8PDw4A==",
  "8PDw8PDgcnABogFgASKAcnAycAEiAXANfwsGQAmvBmAHLwdwjwwJAjALLwJgDR8NAnANnwwBIAmvBmANLwtwvwggBC8JUAYvBoANHw4tTwggCR8OfQVQBE8BYM8IIAkvAkANHw2QDR8GMAQNLwEQCR8J4AlPCGAvBDADCA4vBRABDh8LMAYvA5ANHwZABC8GEAkfCeAOHwwfDmAvBFACDh8NIAcvBBACDR8JoA0fBlAvBxAJHwnQBh8NAS8EUC8EYAcvBCANHwsQCB8OAqANHwZAAi8GEAkfCdALHwkACx8IUC8EYAEOHwggBC8EAg0fCLANHwYwAQsvAxAJHw1rCkACLwQABR8OAUAvBHALHwowCh8LCR8NwA0fDCsMDi8NIAmfDUAHHw0QAQ4fB0AvBHAJHwswAg5PBsANnw0CIAmfDUANHwggCB8LQC8EcAkfC0AIPwnQDY8JAjAJHwtmBTAELw4tDi8BMC8EcAsfC0ABDS8C0A0fCRYILwRACR8JsAmvCDAvBHAOHwhQCB8L4A0fBiALHw0BMAkfCbAOrw4wLwRgBi8EUAgfC+ANHwYgBC8IMAkfCaAGLwVEBi8EIC8EUAINHw1gCB8L4A0fBjAJHw4CIAkfCaALHwtgDB8IIC8EMAEIDi8GYAgfC+ANHwYwAg4fCyAJHw17CAACLwZgCB8OARAvDj1PCHAIHwvgDR8GQAgvBBAJrwkABx8OcAEvBhC/B4AIHwvgDR8GQAEOHw0BAAmvCQANHwmACx8LEI8OCAKQCB8L4CQBUAIkAQADpAIBJAGAAiQQZAMCwAIUA/Dw8PDw8DA="
];
function decodeTbIconMask(iconId) {
  const mw = iconId === 19 ? 90 : 32, mh = iconId === 19 ? 22 : 32;
  const total = mw * mh;
  const bin = (typeof atob === 'function') ? atob(TB_ICON_RLE_B64[iconId])
    : Buffer.from(TB_ICON_RLE_B64[iconId], 'base64').toString('binary');
  const out = new Uint8Array(total);
  let idx = 0;
  for (let i = 0; i < bin.length && idx < total; i++) {
    const code = bin.charCodeAt(i) & 0xFF;
    const nib = code & 0x0F;
    const run = Math.min((code >> 4) + 1, total - idx);
    if (nib) out.fill(nib * 17, idx, idx + run);
    idx += run;
  }
  return { id: ++_maskSeq, w: mw, h: mh, data: out, kind: 'tb' };
}

/* ---------------- dock probe ---------------- */
/* Dock order is NOT the program directory order (packages emit programs in
 * build order). Probe the theme's own dock labels from its bytecode text
 * draws: prefer PROG_LEFT_MENU when it draws dock captions, else PROG_COCKPIT.
 * A contiguous permutation of the present modal labels gives the theme dock
 * slot order and its localized label (消息/訊息, 电量/功率/同步率, ...). */
function probeDockLayout(pkg) {
  const DOCK_LABELS = {
    '消息': 6, '訊息': 6, '信息': 6, '讯息': 6, '簡訊': 6,
    '导航': 7, '導航': 7,
    '电量': 3, '電量': 3, '功率': 3, '同步率': 3, '电池': 3, '電池': 3,
    '音乐': 4, '音樂': 4,
    '行程': 5,
    '设置': 9, '設定': 9
  };
  const KNOWN = [3, 4, 5, 6, 7, 9];
  const NON_DOCK = new Set([0, 1, 2, 8, 10]);
  const present = Array.from(pkg.progs.keys()).filter(function (p) { return !NON_DOCK.has(p); });
  const result = { programs: [], labels: {} };
  if (!present.length) return result;
  const scan = function (pid) {
    if (!pkg.progs.has(pid)) return [];
    const range = pkg.progs.get(pid);
    const start = range[0], count = range[1];
    const seq = [];
    for (let i = start; i < start + count && i < pkg.code.length; i++) {
      const word = pkg.code[i];
      if (word[0] !== OP.A8_TEXT) continue;
      const text = pkg.getStr(word[6] >>> 0);
      const program = DOCK_LABELS[text];
      if (program === undefined) continue;
      const last = seq[seq.length - 1];
      if (last && last.program === program) { last.count++; continue; }
      seq.push({ program: program, label: text, count: 1 });
    }
    return seq;
  };
  const knownPresent = present.filter(function (p) { return KNOWN.indexOf(p) >= 0; });
  const target = new Set(knownPresent);
  let chosen = [];
  for (const pid of [NTM.PROG_LEFT_MENU, NTM.PROG_COCKPIT]) {
    const seq = scan(pid);
    if (!seq.length) continue;
    if (target.size > 0 && seq.length >= target.size) {
      let best = null, bestScore = -1;
      for (let i = 0; i + target.size <= seq.length; i++) {
        const window = seq.slice(i, i + target.size);
        const seen = new Set(window.map(function (x) { return x.program; }));
        if (seen.size !== target.size || !window.every(function (x) { return target.has(x.program); })) continue;
        // Dock labels are drawn repeatedly (selected/unselected branches);
        // stray labels elsewhere in the program are usually single draws.
        const score = window.reduce(function (sum, x) { return sum + (x.count || 1); }, 0);
        if (score > bestScore) { best = window; bestScore = score; }
      }
      if (best) chosen = best;
    }
    if (chosen.length) break;
  }
  if (chosen.length) {
    result.programs = chosen.map(function (x) { return x.program; });
    for (const item of chosen) result.labels[item.program] = item.label;
  } else {
    for (const pid of [NTM.PROG_LEFT_MENU, NTM.PROG_COCKPIT]) {
      for (const item of scan(pid)) {
        if (present.indexOf(item.program) >= 0 && !(item.program in result.labels)) {
          result.labels[item.program] = item.label;
        }
      }
    }
  }
  return result;
}

/* ---------------- package ---------------- */
let _maskSeq = 0;
class NtmPackage {
  constructor(blob) {
    this.blob = blob;
    const dv = new DataView(blob.buffer, blob.byteOffset, blob.byteLength);
    const u16 = o => dv.getUint16(o, true), u32 = o => dv.getUint32(o, true), i16 = o => dv.getInt16(o, true);
    this.magic = u32(0);
    if (this.magic !== NTM.MAGIC) throw new Error('bad magic');
    // header layout: <IHHIIIHHI20s32sIHHIIIIIIHHIII  (128 bytes)
    this.canvasW = u16(20); this.canvasH = u16(22); this.flags = u32(24);
    const dec = new TextDecoder('utf-8');
    const cstr = (o, len) => { const s = blob.subarray(o, o + len); const z = s.indexOf(0);
      return dec.decode(z < 0 ? s : s.subarray(0, z)); };
    this.slug = cstr(28, 20); this.title = cstr(48, 32);
    const fontDirOff = u32(80), fontCount = u16(84), spriteCount = u16(86);
    const spriteDirOff = u32(88), alphaPoolOff = u32(92), alphaPoolLen = u32(96);
    const strPoolOff = u32(100), strPoolLen = u32(104), paletteOff = u32(108);
    const paletteCount = u16(112), progCount = u16(114), progDirOff = u32(116);
    this._codeOff = u32(120); this._codeWords = u32(124);
    // NinebotDebug: bound untrusted lengths before allocating image masks.
    if (alphaPoolOff + alphaPoolLen > blob.length || strPoolOff + strPoolLen > blob.length ||
        this._codeOff + this._codeWords * 16 > blob.length || this._codeWords > 65535 ||
        fontCount > 256 || spriteCount > 4096 || progCount > 256) throw new Error('主题目录异常');
    let pixels = 0, glyphCount = 0;
    const checkMask = (w, h, off, size) => {
      pixels += w * h;
      if (w > 4096 || h > 4096 || pixels > 24 * 1024 * 1024 || off + size > alphaPoolLen)
        throw new Error('图像数据超出预览范围');
    };
    this.alphaPool = blob.subarray(alphaPoolOff, alphaPoolOff + alphaPoolLen);
    this.strPool = blob.subarray(strPoolOff, strPoolOff + strPoolLen);
    this.palette = [];
    for (let i = 0; i < paletteCount; i++) { const v = u32(paletteOff + i * 4);
      this.palette.push([v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255]); }
    this.fonts = [];
    for (let i = 0; i < fontCount; i++) {
      const o = fontDirOff + i * 16;
      const fid = u16(o), lineH = u16(o + 2), ascent = i16(o + 4), gcnt = u16(o + 6);
      const gtblOff = u32(o + 8), fflags = u32(o + 12);
      const isRle = (fflags & NTM.FONT_FLAG_RLE) !== 0;
      glyphCount += gcnt;
      if (glyphCount > 32768 || gtblOff + gcnt * 20 > blob.length) throw new Error('字库数据异常');
      const glyphs = new Map();
      for (let j = 0; j < gcnt; j++) {
        const go = gtblOff + j * 20;
        const cp = u32(go), advX = i16(go + 4), offX = i16(go + 6), offY = i16(go + 8);
        const gw = u16(go + 10), gh = u16(go + 12), pad = u16(go + 14), aoff = u32(go + 16);
        let mask = null;
        if (gw > 0 && gh > 0) {
          checkMask(gw, gh, aoff, isRle ? pad : gw * gh);
          const data = isRle ? decodeA8Rle(this.alphaPool.subarray(aoff, aoff + pad), gw * gh)
                             : this.alphaPool.slice(aoff, aoff + gw * gh);
          mask = { id: ++_maskSeq, w: gw, h: gh, data, kind: 'glyph' };
        }
        glyphs.set(cp, { advX, offX, offY, w: gw, h: gh, mask });
      }
      this.fonts.push({ id: fid, lineH, ascent, scanline: (fflags & NTM.FONT_FLAG_SCANLINE) !== 0, rle: isRle, glyphs });
    }
    this.sprites = [];
    for (let i = 0; i < spriteCount; i++) {
      const o = spriteDirOff + i * 16;
      const sw = u16(o), sh = u16(o + 2), fmt = blob[o + 4];
      const doff = u32(o + 8), dlen = u32(o + 12);
      checkMask(sw, sh, doff, fmt === NTM.SPR_FMT_A8_RLE ? dlen : sw * sh);
      const data = fmt === NTM.SPR_FMT_A8_RLE ? decodeA8Rle(this.alphaPool.subarray(doff, doff + dlen), sw * sh)
                                              : this.alphaPool.slice(doff, doff + sw * sh);
      this.sprites.push({ w: sw, h: sh, fmt, mask: { id: ++_maskSeq, w: sw, h: sh, data, kind: 'sprite' } });
    }
    this.progs = new Map();
    for (let i = 0; i < progCount; i++) {
      const o = progDirOff + i * 8;
      if (u16(o + 2) + u16(o + 4) > this._codeWords) throw new Error('主题程序范围异常');
      this.progs.set(u16(o), [u16(o + 2), u16(o + 4)]);
    }
    this.code = [];
    for (let pc = 0; pc < this._codeWords; pc++) {
      const o = this._codeOff + pc * 16;
      this.code.push([blob[o], blob[o + 1], blob[o + 2], blob[o + 3],
                      dv.getFloat32(o + 4, true), dv.getFloat32(o + 8, true), u32(o + 12)]);
    }
  }
  getStr(off) {
    const text = this.strPool.subarray(off, off + 4096);
    let end = text.indexOf(0); if (end < 0) end = text.length;
    return new TextDecoder('utf-8').decode(text.subarray(0, end));
  }
  pal(idx) { return (idx >= 0 && idx < this.palette.length) ? this.palette[idx] : [234, 126, 20, 255]; }
}

/* ---------------- VM ---------------- */
const MSG_META = [
  [0, 0, 2, '胎压异常预警', '前轮 1.8 bar 偏低，请检查胎压'],
  [1, 1, 2, '整车故障码', '检测到系统预警，请停车检查'],
  [2, 2, 1, '蓝牙来电 / 通知', '138****8888 来电'],
  [3, 3, 1, '边撑未收起', '请先收起边撑再启动骑行'],
  [4, 4, 0, '龙头锁已上锁', '解锁龙头锁后即可切换 READY'],
];
const NAVI_ACTIONS = ['左转','右转','左前方','右前方','左后方','右后方','掉头','直行','到达目的地','进入环岛','驶出环岛','进入隧道','进入服务区','收费站','靠左行驶','靠右行驶','环岛右转','右侧掉头','继续直行','顺行','向左并线','向右并线'];
let SET_CAT_TITLES = ['车辆控制', '声光与屏幕', '设备信息', '仪表设置'];
let SET_CAT_FIRST = [0, 9, 0, 14], SET_CAT_COUNT = [9, 5, 0, 6];
let SET_DEFS = [
  [0,'新国标 25 码','最高显示速度锁定 25 km/h',['关闭','开启']],
  [1,'能量回收','滑行与刹车回收力度',['关闭','弱','标准']],
  [0,'边撑感应','放下边撑自动切入 P 档',['关闭','开启']],
  [0,'坐垫感应','离座防误拧油门保护',['关闭','开启']],
  [0,'TCS 牵引力控制','仅查看，请在九号出行 App 中调整',['关闭','开启']],
  [2,'自动关机','静止超时自动下电时长',['关闭','1分钟','3分钟','5分钟','10分钟','15分钟']],
  [1,'灯光模式','自动感应或手动控制',['自动','常开','常关']],
  [0,'ABS 防抱死','仅查看，请在九号出行 App 中调整',['关闭','开启']],
  [3,'自定义按键','点击切换车把自定义功能',['未设置','定速巡航','推车助力','能量回收','坐桶开启','大灯切换','双闪','倒车','切换模式','音乐播放','静音','一键锁车']],
  [1,'屏幕亮度','背光等级与自动调光',['自动','20%','50%','80%','100%']],
  [3,'音量调节','短按发送一次音量脉冲',['音量 +']],
  [1,'提示音风格','车辆解锁与转向音效',['默认','科技','运动','静音']],
  [0,'蓝牙媒体','手机音频连接状态',['未连接','已连接']],
  [1,'提示音量','仪表系统音效音量',['低','中','高']],
  [1,'主题风格','内置默认界面风格',['运动','极简']],
  [0,'氮气加速动画','急加速视觉增强开关',['关闭','开启']],
  [1,'氮气触发延时','满足条件后等待时长',['0.0秒','0.5秒','1.0秒','1.5秒','2.0秒']],
  [1,'背景风格','驾驶舱氛围灯带样式',['呼吸光','纯黑']],
  [2,'外部主题管理','切换内置或 /data 外部主题',null],
  [3,'退出设置','返回主驾驶舱界面',['返回']],
];
let SET_VALS_DEFAULT = [0,1,1,1,1,2,0,1,1,3,0,0,1,1,0,1,2,0,1,0];

/* Shared settings catalog (App/Resources/Simulator/settings_defs.json) is
 * injected by the host so simulator UI, vm.js and the health matrix share one
 * SET_DEFS source of truth. Returns true when the catalog was accepted. */
function setSettingsCatalog(catalog) {
  if (!catalog || !Array.isArray(catalog.categories) || !Array.isArray(catalog.rows)) return false;
  if (catalog.categories.length !== 4 || catalog.rows.length !== 20) return false;
  const cats = catalog.categories.slice().sort((a, b) => (Number(a.index) || 0) - (Number(b.index) || 0));
  const rows = catalog.rows.slice().sort((a, b) => (Number(a.index) || 0) - (Number(b.index) || 0));
  for (let i = 0; i < rows.length; i++) {
    if (Number(rows[i].index) !== i) return false;
  }
  SET_CAT_TITLES = cats.map(c => String(c.title || ''));
  SET_CAT_FIRST = cats.map(c => Math.max(0, Math.floor(Number(c.firstRow) || 0)));
  SET_CAT_COUNT = cats.map(c => Math.max(0, Math.floor(Number(c.rowCount) || 0)));
  SET_DEFS = rows.map(r => [
    Math.max(0, Math.floor(Number(r.kind) || 0)),
    String(r.title || ''),
    String(r.detail || ''),
    (r.options === null || r.options === undefined) ? null : r.options.map(String),
  ]);
  SET_VALS_DEFAULT = rows.map(r => Math.max(0, Math.floor(Number(r.defaultValue) || 0)));
  return true;
}

class NtmVM {
  constructor(pkg, gfx) {
    this.pkg = pkg; this.gfx = gfx;
    this.reg = new Float64Array(64);
    this.state = new Float64Array(32);
    this.chargeState = new Float64Array(32);
    this.popupState = new Float64Array(32);
    this.arg = new Float64Array(8);
    this.ofsX = 0; this.ofsY = 0; this.alphaMul = 1;
    this.pathPts = [];
    this.bootActive = 0; this.bootTime = 0;
    this.bootCompleted = false;
    this.lastBootRequest = 0; this.lastBootSkip = 0;
    this.lastSetEditPulse = 0; this.editPulseFrame = 0;
    this.editPulsePhase = 0; this.pendingEditPulse = false; this.editPulseQueue = 0; this.editLevelLatched = false;
    this.wasCharging = 0; this.chargeTime = 0;
    this.pwrCurve = new Float64Array(96); this.pwrCurveHead = 0;
    this.musicTitle = '60%的日常 · 街区混音'; this.musicArtist = 'Random Play · 磁带电台';
    this.musicLyricCur = '在光影交错的街头穿行'; this.musicLyricPrev = '午夜的风拂过仪表盘';
    this.naviRoad = '深南大道'; this.naviActive = 1; this.naviVideoBg = 0; this.naviIcon = 1;
    this.naviStepM = 350; this.naviRemM = 4200; this.naviRemS = 720; this.naviLights = 2;
    this.msgVisible = 0b01001; this.msgSel = 0; this.smsgRaw = '138****8888 来电';
    this.msgLevels = [-1, -1, -1, -1, -1]; this.msgTitles = ['', '', '', '', '']; this.msgBodies = ['', '', '', '', ''];
    this.setCat = 0; this.setRow = 0; this.setFocus = 1; this.setEdit = 0; this.setScrollY = 0;
    this.setVals = SET_VALS_DEFAULT.slice();
    this.setNavAnim = 0; this.setRowAnim = 0; this.setFocusAnim = 1;
    this.sysZeroRam = 0; this.sysFps = 60; this.sysRenderMs = 5; this.sysRotateMs = 2;
    this.castPhase = 0; this.castErr = 0; this.castHint = 0;
    this.indBeamMode = 1; this.indPosLight = 1; this.indCruise = 0; this.indAbsMode = 1;
    this.indSideStand = 0; this.indHeadLock = 0; this.indTpErr = 0; this.indObdFault = 0; this.indHeatedGrip = 0;
    this.indAbsState = 1; this.indAutoLight = 0; this.indBleConn = 1; this.indGpsBars = 3; this.indWeatherValid = 1;
    this.reverseState = 0; this.gearRaw = 3; this.volumePct = 0; this.volumeTrig = 0; this.volumeDir = 0;
    this.weatherType = 0; this.weatherFlag = 0; this.weatherWarn = 0;
    this.callState = 0; this.callElapsedS = 0; this.callContact = '';
    this.inputEvent = 0; this.inputCount = 0; this.inputLast = 0;
    this.batVoltVOv = null; this.batVoltMvOv = null; this.auxVoltVOv = null; this.auxVoltMvOv = null;
    this.wasPopup = 0; this.popupActive = 0; this.popupMix = 0; this.popupLevel = 1;
    this.popupSrc = 4; this.popupId = 103;
    this.popupTitle = '胎压异常预警'; this.popupText = '检测到前轮胎压偏低，请减速并及时检查补气';
    this.tbIconCache = {};
    const hm = NtmVM.bakeHexMasks(); this.hexFillMask = hm[0]; this.hexEdgeMask = hm[1];
    this.lastOps = 0; this.opHistogram = null;
  }
  static bakeHexMasks() {
    const fill = new Uint8Array(47 * 47), edge = new Uint8Array(47 * 47);
    for (let dy = -23; dy < 24; dy++) for (let dx = -21; dx < 22; dx++) {
      const adx = Math.abs(dx), ady = Math.abs(dy);
      const dIn = Math.max(adx, adx * 0.5 + ady * 0.8660254);
      const i = (dy + 23) * 47 + (dx + 23);
      if (dIn <= 18.6) fill[i] = 255;
      if (dIn >= 18.25 && dIn <= 20.15) {
        const a = 1 - Math.abs(dIn - 19.20) / 0.95;
        if (a > 0.04) edge[i] = Math.round(cl(a * 255, 0, 255));
      }
    }
    return [{ id: ++_maskSeq, w: 47, h: 47, data: fill, kind: 'hex' },
            { id: ++_maskSeq, w: 47, h: 47, data: edge, kind: 'hex' }];
  }
  reset() {
    this.reg.fill(0); this.state.fill(0); this.chargeState.fill(0); this.popupState.fill(0); this.arg.fill(0);
    this.bootActive = 0; this.bootTime = 0; this.wasCharging = 0; this.chargeTime = 0;
  }
  applySettingsOpts(opts, modalProg) {
    if (!opts) return;
    if (this.editPulseFrame > 0) {
      // Pulse is held for exactly one rendered frame; drop it before re-applying level/last state.
      this.editPulseFrame = 0;
      this.setEdit = 0;
    }
    // Edit-pulse re-arm: a pulse is one high frame followed by one forced
    // low frame. While the editing level stays high after that, the level
    // is latched low so its resumption cannot fake a second rising edge;
    // the latch clears when the level drops. Every pulse token therefore
    // yields exactly one EXT_SET_EDIT rising edge for themes that trigger
    // on it (accent/appearance piggybacks), including wheel ticks inside
    // an edit session. The low frame cannot double-fire value-watch
    // themes: the watch prev is stored on the pulse frame itself.
    let pulseLowFrame = false;
    if (this.editPulsePhase === 1) { pulseLowFrame = true; this.editPulsePhase = 0; this.editLevelLatched = true; }
    if (opts.setCat !== undefined) {
      const cat = Math.max(0, Math.min(3, Math.floor(Number(opts.setCat) || 0)));
      if (cat !== this.setCat) { this.setCat = cat; this.setEdit = 0; }
      const first = SET_CAT_FIRST[cat], cnt = SET_CAT_COUNT[cat];
      if (cnt === 0) this.setRow = first;
      else if (!(this.setRow >= first && this.setRow < first + cnt)) this.setRow = first;
    }
    if (opts.setRow !== undefined) {
      const cat = Math.max(0, Math.min(3, this.setCat));
      const first = SET_CAT_FIRST[cat], cnt = SET_CAT_COUNT[cat];
      let row = Math.floor(Number(opts.setRow) || 0);
      row = cnt > 0 ? Math.max(first, Math.min(first + cnt - 1, row)) : first;
      this.setRow = row;
    }
    if (opts.setFocus !== undefined) this.setFocus = Number(opts.setFocus) >= 0.5 ? 1 : 0;
    if (opts.setEdit !== undefined) {
      const cat = Math.max(0, Math.min(3, this.setCat));
      const cnt = SET_CAT_COUNT[cat];
      this.setEdit = (cnt > 0 && Number(opts.setEdit) >= 0.5) ? 1 : 0;
    }
    if (opts.setEditPulse !== undefined) {
      const pulse = Math.floor(Number(opts.setEditPulse) || 0);
      if (pulse !== this.lastSetEditPulse) {
        const delta = pulse - this.lastSetEditPulse;
        this.lastSetEditPulse = pulse;
        if (pulse > 0 && delta > 0) {
          const pcat = Math.max(0, Math.min(3, this.setCat));
          const pcnt = SET_CAT_COUNT[pcat];
          if (pcnt > 0) {
            // Queue every token increment (the Swift throttle can
            // coalesce rapid taps into a delta > 1). Pulses are emitted
            // one per high/low frame pair below; a token arriving on
            // the forced-low frame waits in the queue instead of being
            // overwritten by that low frame (the old code lost it, so
            // rapid taps at low frame rates silently did nothing).
            this.editPulseQueue += delta;
            this.pendingEditPulse = true;
          }
        }
      }
    }
    if (this.editPulseQueue > 0 && modalProg === NTM.PROG_MODAL_SET && this.editPulsePhase === 0 && !pulseLowFrame) {
      this.editPulseQueue -= 1;
      this.pendingEditPulse = this.editPulseQueue > 0;
      this.setEdit = 1; this.editPulseFrame = 1; this.editPulsePhase = 1;
    }
    if (pulseLowFrame) this.setEdit = 0;
    else if (this.editLevelLatched && this.editPulsePhase === 0) {
      if (opts.setEdit !== undefined && Number(opts.setEdit) < 0.5) this.editLevelLatched = false;
      else this.setEdit = 0;
    }
    if (opts.setVals !== undefined && opts.setVals && typeof opts.setVals === 'object') {
      this.setVals = SET_VALS_DEFAULT.slice();
      for (const k of Object.keys(opts.setVals)) {
        const i = parseInt(k, 10);
        if (!(i >= 0 && i < 20)) continue;
        const defOpts = SET_DEFS[i][3];
        const nopts = i === 18 ? 2 : (defOpts ? defOpts.length : 1);
        let v = Math.floor(Number(opts.setVals[k]) || 0);
        v = nopts > 1 ? ((v % nopts) + nopts) % nopts : 0;
        this.setVals[i] = v;
      }
    }
    const cat = Math.max(0, Math.min(3, this.setCat));
    const first = SET_CAT_FIRST[cat], cnt = SET_CAT_COUNT[cat];
    if (cnt === 0) this.setRow = first;
    const rowInCat = cnt > 0 ? Math.max(0, this.setRow - first) : 0;
    this.setNavAnim = cat;
    this.setRowAnim = rowInCat;
    this.setFocusAnim = this.setFocus;
    this.setScrollY = rowInCat * 48;
  }
  pushPowerSample(w) { this.pwrCurve[this.pwrCurveHead] = w; this.pwrCurveHead = (this.pwrCurveHead + 1) % 96; }

  populateRegs(t, dt, dockCursor, menuPopT, cardAnim) {
    const r = this.reg, g = (k, d) => (t[k] !== undefined ? t[k] : d);
    r[NTM.NR_DT] = dt; r[NTM.NR_TIME_S] = g('time_s', 0); r[NTM.NR_SPEED] = g('speed', 0);
    const hill = g('hill_hold', 0) >= 0.5;
    r[NTM.NR_POWER_W] = hill ? 0 : g('power_w', 0);
    r[NTM.NR_PEAK_PWR_W] = g('peak_pwr_w', Math.max(0, g('power_w', 0)));
    r[NTM.NR_BAT_PCT] = g('bat_pct', 76); r[NTM.NR_RANGE_KM] = g('range_km', 41);
    r[NTM.NR_NOS_PCT] = g('nos_pct', 80);
    r[NTM.NR_GEAR_ID] = hill ? 0 : g('gear_id', 0);
    r[NTM.NR_READY] = g('ready', 0); // READY 独立下发：坡道驻车可与 READY 共存
    r[NTM.NR_NITRO_ACT] = g('nitro_act', 0);
    r[NTM.NR_F_TP_BAR] = g('f_tp_bar', 2.4); r[NTM.NR_R_TP_BAR] = g('r_tp_bar', 2.5);
    r[NTM.NR_F_TP_TEMP] = g('f_tp_temp', 28); r[NTM.NR_R_TP_TEMP] = g('r_tp_temp', 30);
    r[NTM.NR_AMB_TEMP] = g('amb_temp', 18); r[NTM.NR_ODO_KM] = g('odo_km', 23720);
    r[NTM.NR_TRIP_KM] = g('trip_km', 25.5); r[NTM.NR_TRIP_SEC] = g('trip_sec', 2546);
    r[NTM.NR_AVG_KMH] = g('avg_kmh', 31); r[NTM.NR_MAX_KMH] = g('max_kmh', 58);
    r[NTM.NR_HOUR] = g('hour', 15); r[NTM.NR_MIN] = g('minute', 7);
    r[NTM.NR_BT_CONN] = g('bt_conn', 1); r[NTM.NR_MUSIC_CONN] = g('music_conn', 1);
    r[NTM.NR_MUSIC_PLAY] = g('music_play', 1); r[NTM.NR_MUSIC_PROG] = g('music_prog', 92);
    r[NTM.NR_MUSIC_DUR] = g('music_dur', 238); r[NTM.NR_MUSIC_RATIO] = g('music_ratio', 92 / 238);
    r[NTM.NR_DOCK_CURSOR] = dockCursor; r[NTM.NR_MENU_POP_T] = menuPopT; r[NTM.NR_CARD_ANIM] = cardAnim;
    r[NTM.NR_SHUTTER_CY] = hill ? 1 : 232;
    r[NTM.NR_BEAM_ON] = g('beam_on', 0); r[NTM.NR_SIGNAL_LVL] = g('signal_lvl', 4);
    const charging = g('charging', 0) >= 0.5;
    if (!charging) { this.wasCharging = 0; this.chargeTime = 0; }
    else if (!this.wasCharging) { this.wasCharging = 1; this.chargeTime = 0; this.chargeState.fill(0); }
    else { this.chargeTime += dt; if (this.chargeTime >= 1066) this.chargeTime -= 1056; }
    const hazard = g('hazard', 0) >= 0.5;
    r[NTM.NR_TURN_L] = hazard ? 0 : g('turn_l', 0);
    r[NTM.NR_TURN_R] = hazard ? 0 : g('turn_r', 0);
    r[NTM.NR_BOOT_ACTIVE] = this.bootActive; r[NTM.NR_BOOT_TIME] = this.bootTime;
    r[NTM.NR_CUR_DOCK_BTN] = dockCursor; r[NTM.NR_HAS_HW_NOS] = g('has_hw_nos', 1);
    r[NTM.NR_HAZARD] = hazard ? 1 : 0; r[NTM.NR_CHARGING] = g('charging', 0);
    const bat = g('bat_pct', 76);
    r[NTM.NR_CHARGE_FULL] = (g('charge_full', 0) >= 0.5 || (r[NTM.NR_CHARGING] >= 0.5 && bat >= 100)) ? 1 : 0;
    r[NTM.NR_CHARGE_TIME] = this.chargeTime;
    r[NTM.NR_CHARGE_REM_MIN] = g('charge_rem_min', -1);
    r[NTM.NR_BAT1_PCT] = g('bat1_pct', bat); r[NTM.NR_BAT2_PCT] = g('bat2_pct', -1);
    this.batVoltVOv = t.bat_volt_v !== undefined ? t.bat_volt_v : null;
    this.batCurrAOv = t.bat_curr_a !== undefined ? t.bat_curr_a : null;
    this.batCurrMaOv = t.bat_curr_ma !== undefined ? t.bat_curr_ma : null;
    this.batLiveValidOv = t.bat_live_valid !== undefined ? t.bat_live_valid : null;
    this.avgWhKmOv = t.avg_wh_km !== undefined ? t.avg_wh_km : null;
    this.avgWhKmAltOv = t.avg_wh_km_alt !== undefined ? t.avg_wh_km_alt : null;
    this.keyEventOv = {};
    for (let id = EXT.KEY_EVENT_292; id <= EXT.KEY_EVENT_296; id++) {
      const k = 'key_event_' + id;
      if (t[k] !== undefined) this.keyEventOv[id] = Number(t[k]) || 0;
    }
    this.batVoltMvOv = t.bat_volt_mv !== undefined ? t.bat_volt_mv : null;
    this.auxVoltVOv = t.aux_volt_v !== undefined ? t.aux_volt_v : null;
    this.auxVoltMvOv = t.aux_volt_mv !== undefined ? t.aux_volt_mv : null;
    if (t.popup_active !== undefined) this.popupActive = t.popup_active >= 0.5 ? 1 : 0;
    if (t.popup_mix !== undefined) this.popupMix = cl(t.popup_mix);
    else if (t.popup_active !== undefined) this.popupMix = this.popupActive ? 1 : 0;
    if (t.popup_level !== undefined) this.popupLevel = Math.floor(t.popup_level);
    if (t.popup_src !== undefined) this.popupSrc = Math.floor(t.popup_src);
    if (t.popup_id !== undefined) this.popupId = Math.floor(t.popup_id);
    if (t.popup_title !== undefined) this.popupTitle = String(t.popup_title);
    if (t.popup_text !== undefined) this.popupText = String(t.popup_text);
    if (this.popupActive) {
      if (!this.wasPopup) this.popupState.fill(0);
      this.wasPopup = 1;
    } else this.wasPopup = 0;
    const indMap = [['ind_beam_mode','indBeamMode'],['ind_pos_light','indPosLight'],['ind_cruise','indCruise'],
      ['ind_abs_mode','indAbsMode'],['ind_side_stand','indSideStand'],['ind_head_lock','indHeadLock'],
      ['ind_tp_err','indTpErr'],['ind_obd_fault','indObdFault'],['ind_heated_grip','indHeatedGrip'],
      ['ind_abs_state','indAbsState'],['ind_auto_light','indAutoLight'],['ind_ble_conn','indBleConn'],
      ['ind_gps_bars','indGpsBars'],['ind_weather_valid','indWeatherValid'],
      ['reverse_state','reverseState'],['gear_raw','gearRaw'],['volume_pct','volumePct'],['volume_trig','volumeTrig'],['volume_dir','volumeDir'],
      ['weather_type','weatherType'],['weather_flag','weatherFlag'],['weather_warn','weatherWarn']];
    for (const [k, prop] of indMap) if (t[k] !== undefined) this[prop] = Math.floor(t[k]);
    if (t.msg_visible !== undefined) this.msgVisible = Math.floor(t.msg_visible) & 0b11111;
    if (t.msg_sel !== undefined) this.msgSel = Math.floor(t.msg_sel);
    if (Array.isArray(t.msg_levels)) this.msgLevels = t.msg_levels.slice(0, 5).map(v => Math.floor(Number(v) || 0));
    if (Array.isArray(t.msg_titles)) this.msgTitles = t.msg_titles.slice(0, 5).map(v => String(v || ''));
    if (Array.isArray(t.msg_bodies)) this.msgBodies = t.msg_bodies.slice(0, 5).map(v => String(v || ''));
    if (t.call_state !== undefined) this.callState = Math.floor(t.call_state);
    if (t.call_elapsed_s !== undefined) this.callElapsedS = Number(t.call_elapsed_s) || 0;
    if (t.call_contact !== undefined) this.callContact = String(t.call_contact);
  }
  callTimerText() { return fmtCallElapsed(this.callElapsedS); }

  /* ---- drawing helpers (mirror Python VM) ---- */
  pasteA8(mask, dx, dy, col, scanline) {
    const eff = cl((col[3] / 255) * this.alphaMul);
    if (eff <= 0.008 || !mask) return;
    this.gfx.pasteMask(mask, dx, dy, [col[0], col[1], col[2], Math.round(eff * 255)], !!scanline);
  }
  measureText(fi, s) {
    if (fi >= this.pkg.fonts.length) return 0;
    const fd = this.pkg.fonts[fi]; let total = 0;
    for (const ch of s.slice(0, 128)) { const g = fd.glyphs.get(ch.codePointAt(0));
      total += g ? g.advX : Math.floor(fd.lineH / 3); }
    return total;
  }
  drawA8Text(fi, fx, fy, col, align, s) {
    if (!s || fi >= this.pkg.fonts.length) return;
    const fd = this.pkg.fonts[fi];
    const w = this.measureText(fi, s);
    let penX = Math.round(fx + this.ofsX);
    if (align === 1) penX -= Math.floor(w / 2); else if (align === 2) penX -= w;
    const baseY = Math.round(fy + this.ofsY) - Math.floor(fd.lineH / 2) + fd.ascent;
    for (const ch of s.slice(0, 128)) {
      const g = fd.glyphs.get(ch.codePointAt(0));
      if (!g) { penX += Math.floor(fd.lineH / 3); continue; }
      if (g.mask) this.pasteA8(g.mask, penX + g.offX, baseY + g.offY, col, fd.scanline);
      penX += g.advX;
    }
  }
  fillRectAlpha(x0, y0, x1, y1, col) {
    x0 = Math.max(0, x0); y0 = Math.max(0, y0);
    x1 = Math.min(NTM.CANVAS_W, x1); y1 = Math.min(NTM.CANVAS_H, y1);
    if (x0 >= x1 || y0 >= y1 || col[3] <= 2) return;
    this.gfx.fillRect(x0, y0, x1 - x0, y1 - y0, col);
  }
  drawPolyRgba(pts, fill, stroke, lw) {
    if (pts.length < 2) return;
    this.gfx.poly(pts, (fill && fill[3] > 2) ? fill : null,
                  (stroke && stroke[3] > 2 && lw > 0.1) ? stroke : null, lw || 1.5);
  }
  drawChamferPanel(x, y, w, h, ch, fill, border, lw, mode) {
    x += this.ofsX; y += this.ofsY;
    const fa = Math.round(cl(fill[3] * this.alphaMul, 0, 255));
    const ba = Math.round(cl(border[3] * this.alphaMul, 0, 255));
    const fc = [fill[0], fill[1], fill[2], fa], bc = [border[0], border[1], border[2], ba];
    let pts;
    if (mode === 1) pts = [[x + ch, y], [x + w + ch, y], [x + w, y + h], [x, y + h]];
    else if (mode === 2 || ch <= 0.1) pts = [[x, y], [x + w, y], [x + w, y + h], [x, y + h]];
    else if (mode === 3) {
      pts = [[x, y], [x + w - ch, y], [x + w, y + ch], [x + w, y + h], [x + ch, y + h], [x, y + h - ch]];
      this.drawPolyRgba(pts, fa > 2 ? fc : null, null, 1);
      if (lw < 0.5 && fa > 12) {
        const sc = [12, 4, 8, Math.round(0.22 * fa)];
        for (let py = Math.max(0, Math.floor(y + 1)); py < Math.min(NTM.CANVAS_H, y + h); py++) {
          if (py % 3 !== 1) continue;
          const xl = py > y + h - ch ? x + (py - (y + h - ch)) : x;
          const xr = py < y + ch ? x + w - (y + ch - py) : x + w;
          if (xr > xl + 1) this.fillRectAlpha(Math.round(xl), py, Math.round(xr), py + 1, sc);
        }
      } else if (lw >= 2.5 && ba > 2) {
        const barBot = lw < ch ? y + h - ch + lw : y + h;
        this.drawPolyRgba([[x, y], [x + lw, y], [x + lw, barBot], [x, y + h - ch]], bc, null, 1);
      }
      return;
    } else pts = [[x + ch, y], [x + w, y], [x + w, y + h - ch], [x + w - ch, y + h], [x, y + h], [x, y + ch]];
    this.drawPolyRgba(pts, fa > 2 ? fc : null, (ba > 2 && lw > 0.1) ? bc : null, lw);
  }
  drawHexCell(cx, cy, r, fill, stroke, flatTop, lw) {
    cx += this.ofsX; cy += this.ofsY;
    const cs = flatTop ? [1, .5, -.5, -1, -.5, .5] : [.866025, 0, -.866025, -.866025, 0, .866025];
    const sn = flatTop ? [0, -.866025, -.866025, 0, .866025, .866025] : [-.5, -1, -.5, .5, 1, .5];
    const pts = cs.map((c, i) => [cx + r * c, cy + r * sn[i]]);
    this.drawPolyRgba(pts, fill[3] > 2 ? fill : null, stroke[3] > 2 ? stroke : null, lw === undefined ? 2 : lw);
  }
  drawHexGrid(mode, col, altCol, phase, intensity, splitV) {
    const cy0 = (mode === 1 || mode === 4) ? 0 : 31, cy1 = (mode === 1 || mode === 4) ? NTM.CANVAS_H : 418;
    const altA0 = altCol[3] / 255;
    for (let dr = -7; dr < 8; dr++) {
      const cy = 240 + dr * 36;
      if (cy + 24 < cy0 || cy - 24 > cy1) continue;
      const rowXoff = (dr & 1) ? 20.7846 : 0;
      for (let dc = -11; dc < 12; dc++) {
        const cx = Math.round(427 + dc * 41.5692 + rowXoff);
        if (cx + 22 < 0 || cx - 22 > NTM.CANVAS_W) continue;
        let bcol = null, fcol = null;
        if (mode === 0) {
          bcol = [altCol[0], altCol[1], altCol[2], Math.round(cl(altA0 * 0.24 * intensity) * 255)];
          const h = (dr + 16) * 73 + (dc + 16) * 139;
          const sn = Math.sin((h & 31) * 0.25 + phase * 1.9);
          let boost = (((h >> 5) & 7) === 0 && sn > 0.35) ? (sn - 0.35) * 0.70 : 0;
          if (splitV > 0.03) {
            const dist = Math.hypot(cx - 427, cy - 240);
            const w = fmod1(phase * 1.15 - dist / 240);
            if (w < 0.26) boost = Math.max(boost, (1 - w / 0.26) * splitV * 0.55);
          }
          if (boost > 0.02) {
            bcol = [col[0], col[1], col[2], Math.round(cl((0.28 + 0.65 * boost) * intensity) * 255)];
            fcol = [col[0], col[1], col[2], Math.round(cl(0.16 * boost * intensity) * 255)];
          }
        } else if (mode === 1) {
          bcol = [altCol[0], altCol[1], altCol[2], Math.round(cl(0.10 * intensity) * 255)];
          const dist = Math.hypot(cx - 427, cy - 240);
          if (dist >= 68 && dist <= 184) {
            let ang = Math.atan2(cx - 427, -(cy - 240)); if (ang < 0) ang += 2 * Math.PI;
            if (ang / (2 * Math.PI) <= phase) {
              const rk = 0.72 + 0.28 * ((dist - 68) / 116);
              bcol = [col[0], col[1], col[2], Math.round(cl(0.96 * rk * intensity) * 255)];
              fcol = [col[0], col[1], col[2], Math.round(cl(0.44 * rk * intensity) * 255)];
            } else bcol = [col[0], col[1], col[2], Math.round(cl(0.24 * intensity) * 255)];
          }
        } else if (mode === 2) {
          const frontX = splitV >= 0 ? 880 - phase * 1080 : -200 + phase * 1080;
          const d = splitV >= 0 ? cx - frontX : frontX - cx;
          if (d >= 0 && d < 220) {
            const k = (1 - d / 220) * intensity;
            bcol = [col[0], col[1], col[2], Math.round(cl(0.96 * k) * 255)];
            fcol = [col[0], col[1], col[2], Math.round(cl(0.46 * k) * 255)];
          }
        } else if (mode === 3) {
          const ed = Math.hypot((cx - 427) / 360, (cy - 230) / 188);
          if (ed >= 0.62 && ed <= 1.24) {
            const w = fmod1(phase * 2.1 + ed * 1.9);
            if (w < 0.48) {
              const k = (1 - w / 0.48) * intensity;
              bcol = [col[0], col[1], col[2], Math.round(cl(0.95 * k) * 255)];
              fcol = [col[0], col[1], col[2], Math.round(cl(0.42 * k) * 255)];
            } else bcol = [col[0], col[1], col[2], Math.round(cl(0.24 * intensity) * 255)];
          }
        } else if (mode === 4) {
          const siren = 0.5 + 0.5 * Math.sin(phase * 9.6);
          let h = (dr + 16) * 97 + (dc + 16) * 151; h ^= (h >> 3);
          const cw = 0.5 + 0.5 * Math.sin(phase * 7.4 + (h & 63) * 0.09817477);
          const gg = cw * cw * (0.48 + 0.52 * siren);
          bcol = [altCol[0], altCol[1], altCol[2], Math.round(cl((0.26 + 0.26 * siren + 0.46 * gg) * intensity) * 255)];
          fcol = [col[0], col[1], col[2], Math.round(cl((0.05 + 0.13 * siren + 0.28 * gg) * intensity) * 255)];
        } else if (mode === 5) {
          const dist = Math.hypot(cx - 427, cy - 240);
          const d = phase * 680 - dist;
          if (d >= 0 && d < 118) {
            const k = (1 - d / 118) * intensity;
            bcol = [col[0], col[1], col[2], Math.round(cl(0.82 * k) * 255)];
            fcol = [col[0], col[1], col[2], Math.round(cl(0.24 * k) * 255)];
          }
        }
        if (fcol && fcol[3] > 3) this.pasteA8(this.hexFillMask, cx - 23, cy - 23, fcol);
        if (bcol && bcol[3] > 3) this.pasteA8(this.hexEdgeMask, cx - 23, cy - 23, bcol);
      }
    }
  }
  drawDiagBar(x0, x1, yy, hh, step, scr, col) {
    const a = Math.round(cl((col[3] / 255) * this.alphaMul) * 255);
    if (a <= 2 || x1 <= x0 || hh < 1) return;
    const iy0 = Math.max(0, Math.floor(yy)), iy1 = Math.min(NTM.CANVAS_H, Math.floor(yy + hh + 0.5));
    x0 = Math.max(0, x0); x1 = Math.min(NTM.CANVAS_W, x1);
    if (iy0 >= iy1 || x0 >= x1) return;
    const h = iy1 - iy0, sw = step * 0.48;
    const phase = ((scr - x0 - iy0) % step + step) % step;
    const fc = [col[0], col[1], col[2], a];
    for (let px = x0 - h - step + phase; px < x1 + h + step; px += step)
      this.gfx.poly([[px, iy0], [px + sw, iy0], [px + sw - h, iy1], [px - h, iy1]], fc, null, 1, 'diag');
  }
  drawHazardTape(yL, yR, thick, scrollPx, bg, stripe, sprId, stampCol) {
    const dep = this.arg[4]; this.arg[4] = 0;
    yL += this.ofsY; yR += this.ofsY;
    const alpha = cl((stripe[3] / 255) * this.alphaMul);
    if (alpha <= 0.01) return;
    let cx0 = 0, cx1 = NTM.CANVAS_W;
    if (dep > 0.001 && dep < 0.999) cx1 = Math.min(cx1, Math.floor(854 * dep));
    else if (dep < -0.001 && dep > -0.999) cx0 = Math.max(cx0, Math.floor(854 * (1 + dep)));
    if (cx0 >= cx1) return;
    const hh = thick * 0.5;
    const y0 = Math.max(0, Math.floor(Math.min(yL, yR) - hh - 3));
    const y1 = Math.min(NTM.CANVAS_H, Math.floor(Math.max(yL, yR) + hh + 3));
    if (y0 >= y1) return;
    const slope = (yR - yL) / NTM.CANVAS_W;
    const hasSpr = sprId < this.pkg.sprites.length;
    this.gfx.clipPush(cx0, y0, cx1 - cx0, y1 - y0);
    const a8 = Math.round(alpha * 255);
    const bgC = [bg[0], bg[1], bg[2], a8], stC = [stripe[0], stripe[1], stripe[2], a8];
    const yLc = yL + slope * cx0, yRc = yL + slope * cx1;
    this.gfx.poly([[cx0, yLc - hh], [cx1, yRc - hh], [cx1, yRc + hh], [cx0, yLc + hh]], bgC, null, 1, 'hazard');
    const step = 24, scr = Math.floor(scrollPx);
    const off = (((-scr - cx0 - y0) % step) + step) % step;
    const bh = y1 - y0;
    for (let px = cx0 - bh - step + off; px < cx1 + bh + step; px += step)
      this.gfx.poly([[px, y0], [px + 12, y0], [px + 12 - bh, y1], [px - bh, y1]], stC, null, 1, 'hazard');
    if (hasSpr) {
      const ihh = Math.max(2, hh - 5);
      this.gfx.poly([[cx0, yLc - ihh], [cx1, yRc - ihh], [cx1, yRc + ihh], [cx0, yLc + ihh]], stC, null, 1, 'hazard');
    } else {
      this.gfx.polyline([[cx0, yLc - hh + 1], [cx1, yRc - hh + 1]], stC, 2, false, 'hazard');
      this.gfx.polyline([[cx0, yLc + hh - 1], [cx1, yRc + hh - 1]], stC, 2, false, 'hazard');
    }
    this.gfx.clipPop();
    if (hasSpr) {
      const sp = this.pkg.sprites[sprId];
      const sStep = sp.w + 18;
      const phase = ((scr % sStep) + sStep) % sStep;
      const scol = [stampCol[0], stampCol[1], stampCol[2], a8];
      for (let sx = -phase; sx < cx1; sx += sStep) {
        if (sx + sp.w <= cx0) continue;
        const yc = yL + slope * (sx + sp.w * 0.5);
        this.gfx.clipPush(cx0, 0, cx1 - cx0, NTM.CANVAS_H);
        this.pasteA8(sp.mask, sx, Math.floor(yc - sp.h * 0.5), scol);
        this.gfx.clipPop();
      }
    }
  }
  drawSegBar(x, y, w, h, nsegs, ratio, slant, onCol, offA, gradCol) {
    const regenR = cl(this.arg[4]); this.arg[4] = 0;
    x += this.ofsX; y += this.ofsY; ratio = cl(ratio);
    const onC = [onCol[0], onCol[1], onCol[2], Math.round(cl((onCol[3] / 255) * this.alphaMul) * 255)];
    const grC = [gradCol[0], gradCol[1], gradCol[2], Math.round(cl((gradCol[3] / 255) * this.alphaMul) * 255)];
    if (w < h && nsegs === 0) {
      const zeroY = y + h * 0.78;
      this.fillRectAlpha(Math.floor(x), Math.floor(y), Math.floor(x + w), Math.floor(zeroY), [255, 240, 220, Math.round(25 * this.alphaMul)]);
      this.fillRectAlpha(Math.floor(x), Math.floor(zeroY), Math.floor(x + w), Math.floor(y + h), [255, 240, 220, Math.round(15 * this.alphaMul)]);
      if (ratio > 0.005) {
        const topY = Math.floor(zeroY - (zeroY - y) * ratio);
        for (let py = Math.max(0, topY); py < Math.min(NTM.CANVAS_H, zeroY); py++) {
          const gt = (zeroY - py) / (zeroY - y);
          this.fillRectAlpha(Math.floor(x) + 1, py, Math.floor(x + w) - 1, py + 1, mixRgba(onC, grC, cl(gt * 1.15 - 0.15)));
        }
      }
      if (regenR > 0.005)
        this.fillRectAlpha(Math.floor(x) + 1, Math.floor(zeroY), Math.floor(x + w) - 1, Math.floor(zeroY + (y + h - zeroY) * regenR), [120, 235, 40, Math.round(255 * this.alphaMul)]);
      for (let yy = y < -12.5 ? y % 12.5 : y + 12.5; yy < Math.min(NTM.CANVAS_H, y + h); yy += 12.5)
        this.fillRectAlpha(Math.floor(x), Math.floor(yy), Math.floor(x + w), Math.floor(yy + 2.4), [13, 5, 20, Math.round(224 * this.alphaMul)]);
      this.fillRectAlpha(Math.floor(x), Math.floor(y), Math.floor(x) + 1, Math.floor(y + h), [255, 240, 220, Math.round(72 * this.alphaMul)]);
      this.fillRectAlpha(Math.floor(x + w) - 1, Math.floor(y), Math.floor(x + w), Math.floor(y + h), [255, 240, 220, Math.round(64 * this.alphaMul)]);
      this.fillRectAlpha(Math.floor(x) - 2, Math.floor(zeroY) - 1, Math.floor(x + w) + 2, Math.floor(zeroY) + 1, [242, 145, 51, Math.round(230 * this.alphaMul)]);
      return;
    }
    if (nsegs === 1 && w >= h) {
      if (offA > 0.005)
        this.fillRectAlpha(Math.floor(x), Math.floor(y), Math.floor(x + w + 0.5), Math.floor(y + h + 0.5), [onC[0], onC[1], onC[2], Math.round(cl(offA * this.alphaMul) * 255)]);
      const fw = w * ratio;
      if (fw >= 0.8) {
        const col = mixRgba(onC, grC, ratio);
        if (Math.abs(slant) > 0.1) this.drawPolyRgba([[x + slant, y], [x + fw + slant, y], [x + fw, y + h], [x, y + h]], col, null, 1);
        else this.fillRectAlpha(Math.floor(x), Math.floor(y), Math.floor(x + fw + 0.5), Math.floor(y + h + 0.5), col);
      }
      return;
    }
    if (!(nsegs >= 1 && nsegs <= 64)) return;
    const lit = Math.floor(ratio * nsegs + 0.35);
    if (w >= h) {
      const gap = nsegs > 16 ? 2 : 4, sw = (w - gap * (nsegs - 1)) / nsegs;
      for (let i = 0; i < nsegs; i++) {
        const sx = x + i * (sw + gap), t = nsegs > 1 ? i / (nsegs - 1) : 0;
        const dc = mixRgba(onC, grC, t);
        const col = i < lit ? dc : [dc[0], dc[1], dc[2], Math.round(cl(offA * this.alphaMul) * 255)];
        if (Math.abs(slant) > 0.1) this.drawPolyRgba([[sx + slant, y], [sx + sw + slant, y], [sx + sw, y + h], [sx, y + h]], col, null, 1);
        else this.fillRectAlpha(Math.floor(sx), Math.floor(y), Math.floor(sx + sw), Math.floor(y + h), col);
      }
    } else {
      const gap = 3, sh = (h - gap * (nsegs - 1)) / nsegs;
      for (let i = 0; i < nsegs; i++) {
        const sy = (y + h) - (i + 1) * sh - i * gap, t = nsegs > 1 ? i / (nsegs - 1) : 0;
        const dc = mixRgba(onC, grC, t);
        const col = i < lit ? dc : [dc[0], dc[1], dc[2], Math.round(cl(offA * this.alphaMul) * 255)];
        this.fillRectAlpha(Math.floor(x), Math.floor(sy), Math.floor(x + w), Math.floor(sy + sh), col);
      }
    }
  }
  drawSlantSpeed(fi, cx, cy, scale, spd, ghostC, actC) {
    if (fi >= this.pkg.fonts.length) return;
    const fd = this.pkg.fonts[fi];
    const g0 = fd.glyphs.get(48); if (!g0) return;
    spd = Math.max(0, Math.min(199, spd));
    const digs = [Math.floor(spd / 100), Math.floor(spd / 10) % 10, spd % 10];
    const act = [spd >= 100, spd >= 10, true];
    const adv = g0.advX * scale, lh = fd.lineH * scale;
    const startX = cx + this.ofsX - adv * 1.5;
    const baseY = cy + this.ofsY - lh * 0.5 + fd.ascent * scale;
    const scan = fd.scanline && lh >= 32;
    const isUnit = scale >= 0.99 && scale <= 1.01;
    for (let i = 0; i < 3; i++) {
      const d = act[i] ? digs[i] : 0;
      const g = d === 0 ? g0 : fd.glyphs.get(48 + d);
      if (!g || !g.mask) continue;
      const col = act[i] ? actC : ghostC;
      const dx = Math.floor(startX + i * adv + g.offX * scale + 0.5);
      const dy = Math.floor(baseY + g.offY * scale + 0.5);
      if (isUnit) this.pasteA8(g.mask, dx, dy, col, scan && act[i]);
      else {
        const dw = Math.max(1, Math.round(g.w * scale)), dh = Math.max(1, Math.round(g.h * scale));
        const eff = cl((col[3] / 255) * this.alphaMul);
        if (eff > 0.008) this.gfx.pasteMaskScaled(g.mask, dx, dy, dw, dh, [col[0], col[1], col[2], Math.round(eff * 255)], scan && act[i]);
      }
    }
  }
  drawSineScope(x, y, w, h, phase, amp, c1, c2) {
    x += this.ofsX; y += this.ofsY;
    const mid = y + h * 0.5;
    this.fillRectAlpha(Math.floor(x), Math.floor(mid), Math.floor(x + w), Math.floor(mid) + 1, [c1[0], c1[1], c1[2], 64]);
    const steps = 42, dx = w / steps, pts1 = [], pts2 = [];
    for (let i = 0; i <= steps; i++) {
      const px = x + i * dx, t = i / steps, env = Math.sin(t * Math.PI);
      pts1.push([px, mid + Math.sin(t * 14 + phase) * (h * 0.34 * amp * env)]);
      pts2.push([px, mid + Math.sin(t * 14 + phase + 2.5) * (h * 0.28 * amp * env)]);
    }
    this.gfx.polyline(pts1, [c1[0], c1[1], c1[2], Math.round(cl((c1[3] / 255) * this.alphaMul) * 255)], 2, false, 'scope');
    this.gfx.polyline(pts2, [c2[0], c2[1], c2[2], Math.round(cl((c2[3] / 255) * this.alphaMul) * 255)], 2, false, 'scope');
  }
  drawPwrCurve(x, y, w, h, lineC, fillC, gridC) {
    x += this.ofsX; y += this.ofsY;
    const zy = y + h * 0.72;
    this.fillRectAlpha(Math.floor(x), Math.floor(zy), Math.floor(x + w), Math.floor(zy) + 1, gridC);
    const n = 96;
    let maxP = 4000; for (let i = 0; i < n; i++) maxP = Math.max(maxP, this.pwrCurve[i]);
    const pts = [];
    for (let i = 0; i < n; i++) {
      const pw = this.pwrCurve[(this.pwrCurveHead + i) % n];
      const px = x + i * (w / (n - 1));
      const py = cl(zy - (pw / maxP) * (h * 0.66), y + 4, y + h - 4);
      if (pw > 10) this.fillRectAlpha(Math.floor(px), Math.floor(py), Math.floor(px + w / n + 1), Math.floor(zy), fillC);
      pts.push([px, py]);
    }
    this.gfx.polyline(pts, [lineC[0], lineC[1], lineC[2], 255], 2, false, 'curve');
  }
  formatVal(fmt, v) {
    const iv = v >= 0 ? Math.floor(v + 0.5) : Math.ceil(v - 0.5);
    const d10s = () => { const d = Math.floor(Math.abs(v) * 10 + 0.5); return (v < 0 ? '-' : '') + Math.floor(d / 10) + '.' + (d % 10); };
    switch (fmt) {
      case FMT.INT: return '' + iv;
      case FMT.DEC1: { const d = Math.floor(Math.abs(v) * 10 + 0.5); return Math.floor(d / 10) + '.' + (d % 10); }
      case FMT.PCT_INT: return iv + '%';
      case FMT.PCT_1DEC: { const p = Math.floor(v * 10 + 0.5); return Math.floor(p / 10) + '.' + (p % 10) + '%'; }
      case FMT.TIME_HM: return String(Math.floor(this.reg[NTM.NR_HOUR]) % 24).padStart(2, '0') + ':' + String(Math.floor(this.reg[NTM.NR_MIN]) % 60).padStart(2, '0');
      case FMT.TIME_MS: { const s = Math.max(0, iv); return String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0'); }
      case FMT.SIGNED_1DEC: return d10s();
      case FMT.KM: return iv + ' km';
      case FMT.KW: { const d = Math.floor(Math.abs(v) * 0.01 + 0.5); return (v < 0 ? '-' : '') + Math.floor(d / 10) + '.' + (d % 10) + ' kW'; }
      case FMT.BAR: { const d = Math.floor(v * 10 + 0.5); return Math.floor(d / 10) + '.' + (d % 10) + ' bar'; }
      case FMT.DEGC: return iv + '°C';
      case FMT.DEC1_KM: { const d = Math.floor(v * 10 + 0.5); return Math.floor(d / 10) + '.' + (d % 10) + ' km'; }
      case FMT.KMH_INT: return iv + ' km/h';
      case FMT.PEAK_KW: { const d = Math.floor(v * 0.01 + 0.5); return '峰值 ' + Math.floor(d / 10) + '.' + (d % 10) + ' kW'; }
      case FMT.KW_NUM: { const d = Math.floor(Math.abs(v) * 0.01 + 0.5); return (v < 0 ? '-' : '') + Math.floor(d / 10) + '.' + (d % 10); }
      case FMT.SYNC_PCT: { const p = Math.floor(cl(v, 0, 100) * 10 + 0.5); return Math.floor(p / 10) + '.' + (p % 10); }
      case FMT.DEC2: { const d = Math.floor(Math.abs(v) * 100 + 0.5); return (v < 0 ? '-' : '') + Math.floor(d / 100) + '.' + String(d % 100).padStart(2, '0'); }
      default: return String(iv).padStart(2, '0');
    }
  }
  activeMsgs() {
    return MSG_META.filter(m => (this.msgVisible & (1 << m[0])) !== 0).map(m => {
      const i = m[0];
      const lvl = (this.msgLevels && this.msgLevels[i] >= 0) ? this.msgLevels[i] : m[2];
      const title = (this.msgTitles && this.msgTitles[i]) ? this.msgTitles[i] : m[3];
      const body = (this.msgBodies && this.msgBodies[i]) ? this.msgBodies[i] : m[4];
      return [m[0], m[1], lvl, title, body];
    });
  }
  naviIconGroup(ic) {
    if ([8, 11, 12, 13, 14].includes(ic)) return 2;
    if ([9, 10, 15, 16].includes(ic)) return 3;
    if ([6, 17].includes(ic)) return 4;
    if ([0, 2, 4, 20].includes(ic)) return 5;
    if ([1, 3, 5, 21].includes(ic)) return 6;
    return 1;
  }
  readExtReg(id) {
    const msgs = this.activeMsgs();
    const sel = msgs.length ? Math.min(Math.max(0, this.msgSel), msgs.length - 1) : 0;
    if (id === EXT.MSG_COUNT) return msgs.length;
    if (id === EXT.MSG_SEL) return msgs.length ? sel : 0;
    if (id === EXT.MSG_VISIBLE_MASK) return this.msgVisible;
    if (id === EXT.MSG_SEL_KIND) return msgs.length ? msgs[sel][1] : -1;
    if (id === EXT.MSG_SEL_LEVEL) return msgs.length ? msgs[sel][2] : 0;
    if (id >= EXT.MSG_KIND_BASE && id < EXT.MSG_KIND_BASE + 5) { const i = id - EXT.MSG_KIND_BASE; return i < msgs.length ? msgs[i][1] : -1; }
    if (id >= EXT.MSG_LEVEL_BASE && id < EXT.MSG_LEVEL_BASE + 5) { const i = id - EXT.MSG_LEVEL_BASE; return i < msgs.length ? msgs[i][2] : 0; }
    if (id === EXT.NAVI_ACTIVE) return this.naviActive;
    if (id === EXT.NAVI_VIDEO_BG) return this.naviVideoBg;
    if (id === EXT.NAVI_ICON) return this.naviActive ? this.naviIcon : 7;
    if (id === EXT.NAVI_GROUP) return this.naviActive ? this.naviIconGroup(this.naviIcon) : 0;
    if (id === EXT.NAVI_STEP_M) return this.naviActive ? this.naviStepM : 0;
    if (id === EXT.NAVI_REM_M) return this.naviActive ? this.naviRemM : 0;
    if (id === EXT.NAVI_REM_S) return this.naviActive ? this.naviRemS : 0;
    if (id === EXT.NAVI_REM_MIN) return (this.naviActive && this.naviRemS > 0) ? Math.max(1, Math.floor((this.naviRemS + 30) / 60)) : 0;
    if (id === EXT.NAVI_LIGHTS) return this.naviActive ? this.naviLights : 0;
    if (id === EXT.MUSIC_HAS_LYRIC) return this.musicLyricCur ? 1 : 0;
    if (id === EXT.POPUP_ACTIVE) return this.popupActive ? 1 : 0;
    if (id === EXT.POPUP_MIX) return cl(this.popupMix);
    if (id === EXT.POPUP_LEVEL) return this.popupLevel;
    if (id === EXT.POPUP_SRC) return this.popupSrc;
    if (id === EXT.POPUP_ID) return this.popupId;
    if (id === EXT.POPUP_LINES) return this.splitPopup2Lines()[2];
    const cat = Math.max(0, Math.min(3, this.setCat));
    const first = SET_CAT_FIRST[cat], cnt = SET_CAT_COUNT[cat];
    const rowInCat = cnt > 0 ? Math.max(0, this.setRow - first) : 0;
    if (id === EXT.SET_CAT) return cat;
    if (id === EXT.SET_ROW) return this.setRow;
    if (id === EXT.SET_ROW_IN_CAT) return rowInCat;
    if (id === EXT.SET_FOCUS) return this.setFocus;
    if (id === EXT.SET_EDIT) return this.setEdit;
    if (id === EXT.SET_CAT_FIRST) return first;
    if (id === EXT.SET_CAT_COUNT) return cnt;
    if (id === EXT.SET_SCROLL_Y) return this.setScrollY;
    if (id === EXT.SET_SCROLL_RATIO) return cnt > 1 ? rowInCat / Math.max(1, cnt - 1) : 0;
    if (id === EXT.SET_FOCUS_ANIM) return this.setFocusAnim;
    if (id === EXT.SET_NAV_ANIM) return this.setNavAnim;
    if (id === EXT.SET_ROW_ANIM) return this.setRowAnim;
    if (id === EXT.SET_SEG_ANIM) return (this.setRow >= 0 && this.setRow < 20) ? this.setVals[this.setRow] : 0;
    if (id === EXT.SET_PAGE_TRANS) return 1;
    if (id === EXT.SET_THEME_IDX) return this.setVals[18];
    if (id === EXT.SET_THEME_CNT) return 2;
    if (id === EXT.SYS_ZERO_RAM) return this.sysZeroRam;
    if (id === EXT.SYS_FPS) return this.sysFps;
    if (id === EXT.SYS_RENDER_MS) return this.sysRenderMs;
    if (id === EXT.SYS_ROTATE_MS) return this.sysRotateMs;
    // v1.6.5：TCS 关闭切 X1/X2（GEAR_ID 5/6）时 EXT164 上报 2（赛道关闭态），显示为关闭而非开启。
    if (id === EXT.SYS_TCS_ON) { if (this.setVals[4]) return 1; const gid = this.reg[NTM.NR_GEAR_ID]; return (gid === 5 || gid === 6) ? 2 : 0; }
    if (id === EXT.SYS_ABS_ON) return this.setVals[7];
    if (id === EXT.CAST_PHASE) return this.castPhase;
    if (id === EXT.CAST_ERR) return this.castErr;
    if (id === EXT.CAST_HINT) return this.castHint;
    if (id >= EXT.CAST_FIRST_MS && id <= EXT.CAST_LOSS) return 0;
    if (id === EXT.IND_BEAM_MODE) return this.indBeamMode;
    if (id === EXT.IND_POS_LIGHT) return this.indPosLight;
    if (id === EXT.IND_CRUISE) return this.indCruise;
    if (id === EXT.IND_ABS_MODE) return this.indAbsMode;
    if (id === EXT.IND_SIDE_STAND) return this.indSideStand;
    if (id === EXT.IND_HEAD_LOCK) return this.indHeadLock;
    if (id === EXT.IND_TP_ERR) return this.indTpErr;
    if (id === EXT.IND_OBD_FAULT) return this.indObdFault;
    if (id === EXT.IND_HEATED_GRIP) return this.indHeatedGrip;
    if (id === EXT.IND_ABS_STATE) return this.indAbsState;
    if (id === EXT.IND_AUTO_LIGHT) return this.indAutoLight;
    if (id === EXT.IND_BLE_CONN) return this.indBleConn;
    if (id === EXT.IND_GPS_BARS) return Math.max(0, this.indGpsBars);
    if (id === EXT.IND_WEATHER_VALID) return this.indWeatherValid ? 1 : 0;
    if (id >= EXT.WEATHER_TYPE && id <= EXT.WEATHER_WARN) {
      const wt = Math.floor(this.weatherType);
      const T282 = [6, 4, 3, 4, 20, 22, 24, 25, 27, 28, 29, 30, 31, 32, 33, 34, 35];
      const T283 = [36, 37, 38, 39, 1, 2, 2, 5, 6, 6, 6, 4, 4, 5, 3, 3, 3];
      if (wt < 1 || wt > 17) return id === EXT.WEATHER_T282 ? -1 : 0;
      if (id === EXT.WEATHER_TYPE) return wt;
      if (id === EXT.WEATHER_FLAG) return this.weatherFlag ? 1 : 0;
      if (id === EXT.WEATHER_T282) {
        return T282[wt - 1] + ((this.weatherFlag && (wt === 1 || wt === 2 || wt === 4)) ? 1 : 0);
      }
      if (id === EXT.WEATHER_T283) return T283[wt - 1];
      return this.weatherWarn;
    }
    if (id === EXT.VOLUME_PCT) return Math.max(0, Math.min(100, this.volumePct));
    if (id === EXT.VOLUME_TRIG) return this.volumeTrig;
    if (id === EXT.VOLUME_DIR) return this.volumeDir;
    if (id === EXT.REVERSE_STATE) return this.reverseState ? 1 : 0;
    if (id === EXT.GEAR_RAW) return this.gearRaw;
    if (id === EXT.CALL_STATE) return this.callState;
    if (id === EXT.CALL_ELAPSED_S) return this.callElapsedS;
    if (id === EXT.BAT_LIVE_VALID) return this.batLiveValidOv !== null ? (this.batLiveValidOv >= 0.5 ? 1 : 0) : 1;
    if (id === EXT.AVG_WH_KM || id === EXT.AVG_WH_KM_ALT) {
      // v1.7.0 行驶平均能耗 Wh/km（EXT290/291）。上游未公开两寄存器的确切
      // 子分配/缩放；xiaomi_os 实际只读 EXT290 并直接按 Wh/km 显示（钳位
      // 1..999），故模拟器 EXT290 给真实 Wh/km，EXT291 暂同值（可用
      // telem.avg_wh_km_alt 覆盖），待上游公开后再校准。
      if (id === EXT.AVG_WH_KM_ALT && this.avgWhKmAltOv !== null) return this.avgWhKmAltOv;
      if (this.avgWhKmOv !== null) return this.avgWhKmOv;
      const kmh = Math.max(0, this.reg[NTM.NR_AVG_KMH] || 0);
      const watts = Math.max(0, this.reg[NTM.NR_POWER_W] || 0);
      if (kmh < 1 || watts <= 0) return 0;
      return Math.min(250, Math.max(5, watts / kmh));
    }
    if (id >= EXT.KEY_EVENT_292 && id <= EXT.KEY_EVENT_296) {
      // v1.7.0 自定义键短/长按与返回键序号（EXT292..296）；上游未公开确切
      // 子分配，模拟器默认无按键事件（0），可用 telem.key_event_<id> 注入。
      return (this.keyEventOv && this.keyEventOv[id]) || 0;
    }
    if (id === EXT.BAT_CURR_A || id === EXT.BAT_CURR_MA) {
      // v1.6.4 DIS 动力电池电流：放电为正、回充/充电为负（0.01 A / mA 双档）。
      let ma;
      if (this.batCurrMaOv !== null) ma = Math.round(this.batCurrMaOv);
      else if (this.batCurrAOv !== null) ma = Math.round(this.batCurrAOv * 1000);
      else {
        const batPct = this.reg[NTM.NR_BAT_PCT], pwrW = this.reg[NTM.NR_POWER_W];
        const voltV = this.batVoltVOv !== null ? this.batVoltVOv
          : cl(48.2 + 0.128 * batPct - 0.00055 * pwrW, 44, 74);
        // 充电态功率寄存器为 0，按约 600 W 充电功率推导负电流；骑行按功率/电压。
        const watts = this.reg[NTM.NR_CHARGING] >= 0.5 ? -600 : pwrW;
        ma = Math.round(watts / Math.max(1, voltV) * 1000);
      }
      return id === EXT.BAT_CURR_MA ? ma : Math.round(ma / 10) * 0.01;
    }
    if (id >= EXT.BAT_VOLT_V && id <= EXT.AUX_VOLT_MV) {
      const batPct = this.reg[NTM.NR_BAT_PCT], pwrW = this.reg[NTM.NR_POWER_W];
      let mv;
      if (id <= EXT.BAT_VOLT_MV) {
        if (this.batVoltMvOv !== null) mv = Math.round(this.batVoltMvOv);
        else if (this.batVoltVOv !== null) mv = Math.round(this.batVoltVOv * 1000);
        else mv = Math.floor(cl(48.2 + 0.128 * batPct - 0.00055 * pwrW, 44, 74) * 1000 + 0.5);
        mv = Math.max(0, mv);
      } else {
        if (this.auxVoltMvOv !== null) mv = Math.round(this.auxVoltMvOv);
        else if (this.auxVoltVOv !== null) mv = Math.round(this.auxVoltVOv * 1000);
        else {
          if (this.reg[NTM.NR_CHARGING] >= 0.5) mv = 13800;
          else if (this.reg[NTM.NR_READY] >= 0.5) mv = 13200 - (pwrW > 0 ? Math.min(400, Math.floor(pwrW / 20)) : 0);
          else mv = 12200 + Math.floor(batPct) * 6;
          mv = Math.max(11800, Math.min(14200, mv));
        }
      }
      return (id & 1) ? mv : Math.floor((mv + 5) / 10) * 0.01;
    }
    if (id >= EXT.SET_ROW_KIND_BASE && id < EXT.SET_ROW_KIND_BASE + 20) return SET_DEFS[id - EXT.SET_ROW_KIND_BASE][0];
    if (id >= EXT.SET_ROW_VAL_BASE && id < EXT.SET_ROW_VAL_BASE + 20) return this.setVals[id - EXT.SET_ROW_VAL_BASE];
    if (id >= EXT.SET_ROW_NOPT_BASE && id < EXT.SET_ROW_NOPT_BASE + 20) {
      const ri = id - EXT.SET_ROW_NOPT_BASE, opts = SET_DEFS[ri][3];
      return ri === 18 ? 2 : (opts ? opts.length : 1);
    }
    if (id >= EXT.SET_ROW_ANIM_BASE && id < EXT.SET_ROW_ANIM_BASE + 20) {
      const ri = id - EXT.SET_ROW_ANIM_BASE;
      return SET_DEFS[ri][0] === 0 ? this.setVals[ri] : 0;
    }
    return 0;
  }
  measureDynWidth(text, px) {
    if (this.gfx && this.gfx.measureDynText) return this.gfx.measureDynText(text, px);
    let w = 0;
    for (const ch of text) {
      const cp = ch.codePointAt(0);
      if (cp === 0x20) w += px * 0.3;
      else if (cp >= 0x1100) w += px;
      else w += px * 0.58;
    }
    return w;
  }
  splitPopup2Lines() {
    const mw = this.arg[0] > 40 ? cl(this.arg[0], 60, 800) : 462;
    const px = this.arg[1] > 6 ? Math.round(cl(this.arg[1], 8, 48)) : 14;
    const msg = this.popupText || '请检查车辆状态';
    if (this.measureDynWidth(msg, px) <= mw) return [msg, '', 1];
    let splitI = 0;
    for (let i = 1; i <= msg.length; i++) {
      if (this.measureDynWidth(msg.slice(0, i), px) <= mw) splitI = i; else break;
    }
    if (splitI === 0) splitI = 1;
    const l1 = msg.slice(0, splitI), l2 = msg.slice(splitI).replace(/^ +/, '');
    return [l1, l2, l2 ? 2 : 1];
  }
  resolveDynText(src, idx, subIdx) {
    if (src === DYN.MUSIC_TITLE) return this.musicTitle || '未播放媒体';
    if (src === DYN.MUSIC_ARTIST) return this.musicArtist || '蓝牙音频';
    if (src === DYN.NAVI_ROAD) return this.naviActive ? this.naviRoad : '';
    if (src === DYN.MUSIC_LYRIC_CUR) return this.musicLyricCur;
    if (src === DYN.MUSIC_LYRIC_PREV) return this.musicLyricPrev;
    if (src === DYN.NAVI_ACTION) {
      if (!this.naviActive) return '等待手机发起导航';
      return (this.naviIcon >= 0 && this.naviIcon < NAVI_ACTIONS.length) ? NAVI_ACTIONS[this.naviIcon] : '直行';
    }
    if (src === DYN.NAVI_STEP_DIST) { if (!this.naviActive) return '--'; const m = this.naviStepM; return m >= 1000 ? (m / 1000).toFixed(1) + ' km' : m + ' m'; }
    if (src === DYN.NAVI_REM_DIST) { if (!this.naviActive) return '--'; const m = this.naviRemM; return m >= 1000 ? '剩余 ' + (m / 1000).toFixed(1) + ' km' : '剩余 ' + m + ' m'; }
    if (src === DYN.NAVI_REM_TIME) {
      if (!this.naviActive) return '--';
      const mins = Math.max(1, Math.floor((this.naviRemS + 30) / 60));
      return mins >= 60 ? '约 ' + Math.floor(mins / 60) + '小时' + (mins % 60) + '分钟' : '约 ' + mins + ' 分钟';
    }
    if (src === DYN.MSG_TITLE || src === DYN.MSG_BODY) {
      const msgs = this.activeMsgs(); if (!msgs.length) return '';
      const mi = idx < 0 ? this.msgSel : idx;
      if (mi < 0 || mi >= msgs.length) return '';
      return src === DYN.MSG_TITLE ? msgs[mi][3] : msgs[mi][4];
    }
    if (src === DYN.SMSG_RAW) return this.smsgRaw;
    if (src === DYN.POPUP_TITLE) return this.popupTitle;
    if (src === DYN.POPUP_BODY) {
      if (subIdx === 1) return this.callContact;
      if (subIdx === 2) return fmtCallElapsed(this.callElapsedS);
      return this.popupText;
    }
    if (src === DYN.POPUP_LINE1) return this.splitPopup2Lines()[0];
    if (src === DYN.POPUP_LINE2) return this.splitPopup2Lines()[1];
    if (src === DYN.SET_CAT_TITLE) { const c = idx < 0 ? this.setCat : idx; return (c >= 0 && c < 4) ? SET_CAT_TITLES[c] : ''; }
    if ([DYN.SET_ROW_TITLE, DYN.SET_ROW_DESC, DYN.SET_ROW_VAL, DYN.SET_ROW_OPT].includes(src)) {
      const r = idx < 0 ? this.setRow : idx;
      if (r < 0 || r >= 20) return '';
      let opts = SET_DEFS[r][3];
      if (r === 18) opts = ['内置 MiOS', this.pkg.title || this.pkg.slug];
      if (src === DYN.SET_ROW_TITLE) return SET_DEFS[r][1];
      if (src === DYN.SET_ROW_DESC) return SET_DEFS[r][2];
      if (src === DYN.SET_ROW_OPT) return (opts && subIdx >= 0 && subIdx < opts.length) ? opts[subIdx] : '';
      const v = this.setVals[r];
      return (opts && v >= 0 && v < opts.length) ? opts[v] : '' + v;
    }
    if (src === DYN.SYS_SN) return 'DEMO-NTM-150';
    if (src === DYN.SYS_FW_VER) return 'MiOS 1.7.0';
    if (src === DYN.CAST_STATUS) return '待机 / 未投屏';
    if (src === DYN.CAST_DETAIL) return '请在手机九号出行 App 启动导航投屏';
    if (src === DYN.SYS_SUMMARY) {
      if (subIdx === 1) return 'TCS ' + (this.setVals[4] ? '开启' : '关闭') + '  ABS ' + (this.setVals[7] ? '开启' : '关闭');
      return Math.floor(this.sysFps) + ' FPS (' + Math.floor(this.sysRenderMs) + '+' + Math.floor(this.sysRotateMs) + 'ms)';
    }
    return '';
  }
  drawDynText(text, x, y, size, col, align, maxW) {
    if (!text) return;
    const eff = cl((col[3] / 255) * this.alphaMul);
    if (eff <= 0.01) return;
    this.gfx.dynText(text, x + this.ofsX, y + this.ofsY, Math.max(8, Math.min(72, size)),
                     [col[0], col[1], col[2], Math.round(eff * 255)], align, maxW);
  }
  drawNaviIcon(cx, cy, size, col, icon) {
    const eff = cl((col[3] / 255) * this.alphaMul);
    if (eff <= 0.01) return;
    this.gfx.naviIcon(cx + this.ofsX, cy + this.ofsY, size, [col[0], col[1], col[2], Math.round(eff * 255)], icon);
  }
  opColor(palIdx, alphaReg, fAlpha) {
    const cc = this.pkg.pal(palIdx);
    let al;
    if (alphaReg < 64) al = cl(this.reg[alphaReg]);
    else if (fAlpha >= 0) al = cl(fAlpha);
    else al = cc[3] / 255;
    return [cc[0], cc[1], cc[2], Math.round(cl(al * this.alphaMul) * 255)];
  }
  drawSpriteRot(a, b, c, f0, f1, u0) {
    const cx = cl(this.arg[0], -512, 1400) + this.ofsX;
    const cy = cl(this.arg[1], -512, 1024) + this.ofsY;
    const ang = cl(this.arg[2], -1e4, 1e4);
    let sx = (b & 1) ? (f0 > 0 ? f0 : this.arg[3]) : this.arg[3];
    let sy = (b & 1) ? sx : this.arg[4];
    sx = cl(sx, 0.02, 16); sy = cl(sy, 0.02, 16);
    const pivX = cl(this.arg[5], -512, 512), pivY = cl(this.arg[6], -512, 512);
    this.arg[5] = 0; this.arg[6] = 0;
    const sprId = (b & 0x80) ? Math.floor(cl(this.reg[a & 63], 0, 63)) : a;
    if (sprId < 0 || sprId >= this.pkg.sprites.length) return;
    const sp = this.pkg.sprites[sprId];
    if (sp.fmt !== NTM.SPR_FMT_A8_RAW) return;
    const cc = this.pkg.pal(u0 & 127);
    const al = c < 64 ? cl(this.reg[c & 63]) : (f1 >= 0 ? cl(f1) : cc[3] / 255);
    const col = [cc[0], cc[1], cc[2], Math.round(al * 255)];
    const eff = cl((col[3] / 255) * this.alphaMul);
    if (eff <= 0.008) return;
    this.gfx.spriteRot(sp.mask, cx, cy, ang, sx, sy, pivX, pivY, [col[0], col[1], col[2], Math.round(eff * 255)]);
  }
  execProg(progId) {
    const pr = this.pkg.progs.get(progId);
    if (!pr) return false;
    const startOp = pr[0], opCount = pr[1], endOp = startOp + opCount;
    this.ofsX = 0; this.ofsY = 0; this.alphaMul = 1;
    let clipDepth = 0;
    const callStk = [];
    const stBank = progId === NTM.PROG_CHARGE ? this.chargeState
      : (progId === NTM.PROG_POPUP ? this.popupState : this.state);
    const code = this.pkg.code, reg = this.reg, arg = this.arg;
    // The first draw also creates and decodes all sprite canvases on cold WebKit startup.
    // Retain the same instruction budget on every frame.
    const deadline = performance.now() + (this._frameNumber === 1 ? 1500 : 350);
    let pc = startOp, fuel = NTM.VM_FUEL, executed = 0;
    const hist = this.opHistogram;
    // Only the pinned iD6 R7 package supplies this layer. Its boot branch
    // reaches the face after the opening stripes. Leave needles and lamps
    // to the original program, charging the full cost of the replaced ops.
    const dialAt = !this.drawID6Dial ? -1 : progId === NTM.PROG_COCKPIT ? startOp
      : progId === NTM.PROG_BOOT ? startOp + 421 : -1;
    while (pc < endOp && fuel > 0) {
      if ((executed & 31) === 0 && performance.now() > deadline) throw new Error('渲染超时');
      if (pc === dialAt) {
        if (fuel < 214 || pc + 214 > endOp) throw new Error('主题程序范围异常');
        this.drawID6Dial(progId === NTM.PROG_BOOT ? 0 : reg[NTM.NR_GEAR_ID]);
        pc += 214; fuel -= 214; executed += 214;
        continue;
      }
      fuel--; executed++;
      const ins = code[pc];
      const op = ins[0], a = ins[1], b = ins[2], c = ins[3], f0 = ins[4], f1 = ins[5], u0 = ins[6];
      if (hist) hist[op] = (hist[op] || 0) + 1;
      let nextPc = pc + 1;
      const ra = a & 63, rb = b & 63, rc = c & 63;
      const canW = ra >= NTM.NR_IN_BASE;
      switch (op) {
        case OP.RET:
          if (callStk.length) nextPc = callStk.pop(); else { pc = endOp; fuel = fuel; nextPc = endOp; }
          break;
        case OP.SET_IMM: if (canW) reg[ra] = f0; break;
        case OP.MOV: if (canW) reg[ra] = reg[rb]; break;
        case OP.ADD: if (canW) reg[ra] = reg[rb] + reg[rc] + f0; break;
        case OP.SUB: if (canW) reg[ra] = reg[rb] - reg[rc]; break;
        case OP.MUL: if (canW) reg[ra] = reg[rb] * reg[rc] * (f0 === 0 ? 1 : f0); break;
        case OP.DIV_SAFE: if (canW) { const d = reg[rc]; reg[ra] = Math.abs(d) < 1e-4 ? f0 : reg[rb] / d; } break;
        case OP.CLAMP: if (canW) reg[ra] = cl(reg[rb], f0, f1); break;
        case OP.LERP: if (canW) { const lt = f0 > 0 ? f0 : reg[u0 & 63]; reg[ra] = reg[rb] + (reg[rc] - reg[rb]) * cl(lt); } break;
        case OP.SIN: if (canW) reg[ra] = Math.sin(cl(reg[rb] * f0 + f1, -1e6, 1e6)); break;
        case OP.APPROACH: {
          const si = a & 31, tgt = cl(reg[rb], -1e6, 1e6);
          let cur = stBank[si]; const dt = reg[NTM.NR_DT];
          if (cur < tgt) cur = Math.min(tgt, cur + f0 * dt);
          else if (cur > tgt) cur = Math.max(tgt, cur - f1 * dt);
          stBank[si] = cur;
          if (rc >= NTM.NR_IN_BASE) reg[rc] = cur;
          break;
        }
        case OP.STATE_LOAD: if (canW) reg[ra] = stBank[b & 31]; break;
        case OP.STATE_STORE: stBank[a & 31] = reg[rb] + f0; break;
        case OP.CMP_SKIP: {
          const lhs = reg[ra], rhs = b >= 64 ? f0 : reg[rb], cm = c & 7;
          let ok;
          if (cm === 0) ok = lhs < rhs; else if (cm === 1) ok = lhs > rhs;
          else if (cm === 2) ok = Math.abs(lhs - rhs) < 0.01;
          else if (cm === 3) ok = Math.abs(lhs - rhs) >= 0.01;
          else if (cm === 4) ok = lhs <= rhs; else ok = lhs >= rhs;
          if (!ok) nextPc = Math.min(endOp, pc + 1 + u0);
          break;
        }
        case OP.JMP: if (u0 < opCount) nextPc = startOp + u0; break;
        case OP.ARG_F: if (a < 7) { arg[a] = f0; arg[a + 1] = f1; } break;
        case OP.ARG_R: if (a < 7) { arg[a] = reg[rb]; arg[a + 1] = reg[rc]; } break;
        case OP.CLEAR: { const cc = this.pkg.pal(a); this.gfx.clear(cc); break; }
        case OP.SHUTTER_CLIP: {
          if (a >= 64) { if (clipDepth > 0) { this.gfx.clipPop(); clipDepth--; } }
          else {
            const fv = cl(reg[ra]);
            const hh = Math.max(1.5, f1 * 0.5 * fv);
            const y0 = Math.max(0, Math.floor(f0 - hh)), y1 = Math.min(NTM.CANVAS_H, Math.floor(f0 + hh));
            this.gfx.clipPush(0, y0, NTM.CANVAS_W, Math.max(0, y1 - y0)); clipDepth++;
            if (fv > 0.02 && fv < 0.96) {
              const lc = this.pkg.pal(b);
              this.fillRectAlpha(128, Math.floor(f0 - hh), 726, Math.floor(f0 - hh) + 2, lc);
              this.fillRectAlpha(128, Math.floor(f0 + hh) - 2, 726, Math.floor(f0 + hh), lc);
            }
          }
          break;
        }
        case OP.RECT_FILL: {
          const cc = this.pkg.pal(a);
          let al = f0 >= 0 ? cl(f0) : (b < 64 ? cl(reg[b]) : 1);
          al *= this.alphaMul;
          const rx0 = Math.floor(arg[0] + this.ofsX), ry0 = Math.floor(arg[1] + this.ofsY);
          this.fillRectAlpha(rx0, ry0, rx0 + Math.floor(arg[2]), ry0 + Math.floor(arg[3]), [cc[0], cc[1], cc[2], Math.floor(al * 255)]);
          break;
        }
        case OP.RECT_STROKE: {
          const cc = this.pkg.pal(a);
          const al = Math.floor(cl(f1 * this.alphaMul) * 255);
          const x0 = arg[0] + this.ofsX, y0 = arg[1] + this.ofsY, w = arg[2], h = arg[3];
          const rad = u0 > 0 ? (u0 & 0xFF) : 0;
          if (rad > 0.5) this.gfx.rrect(x0, y0, w, h, rad, null, [cc[0], cc[1], cc[2], al], cl(f0, 0.5, 16));
          else this.drawPolyRgba([[x0, y0], [x0 + w, y0], [x0 + w, y0 + h], [x0, y0 + h]], null, [cc[0], cc[1], cc[2], al], cl(f0, 0.5, 16));
          break;
        }
        case OP.CHAMFER_PANEL: {
          const fl = this.pkg.pal(a), br = this.pkg.pal(b);
          this.drawChamferPanel(arg[0], arg[1], arg[2], arg[3], cl(f0, 0, 64),
            [fl[0], fl[1], fl[2], Math.floor(cl(f1) * 255)], br, u0 & 15, (u0 >> 4) & 3);
          break;
        }
        case OP.DIAG_BAR: {
          const stp = (u0 >= 4 && u0 <= 128) ? u0 : 12;
          const x0 = b !== 0 ? Math.floor(arg[0] + this.ofsX) : Math.floor(this.ofsX);
          const x1 = b !== 0 ? Math.floor(arg[1] + this.ofsX) : NTM.CANVAS_W + Math.floor(this.ofsX);
          const scr = (c > 0 && c < 64) ? reg[c] : 0;
          this.drawDiagBar(x0, x1, f0 + this.ofsY, cl(f1, 1, 64), stp, scr, this.pkg.pal(a));
          break;
        }
        case OP.HEX_CELL: {
          const fl = this.pkg.pal(a), br = this.pkg.pal(b);
          this.drawHexCell(arg[0], arg[1], cl(f0, 2, 240), [fl[0], fl[1], fl[2], Math.floor(cl(f1) * 255)], br, c & 1);
          break;
        }
        case OP.HEX_GRID:
          this.drawHexGrid(a, this.pkg.pal(b), this.pkg.pal(c), reg[u0 & 63], cl(f0), cl(f1, -1, 1));
          break;
        case OP.HAZARD_TAPE:
          this.drawHazardTape(arg[0], arg[1], cl(arg[2], 4, 96), arg[3], this.pkg.pal(a), this.pkg.pal(b), c, this.pkg.pal(u0 & 127));
          break;
        case OP.SEG_BAR:
          this.drawSegBar(arg[0], arg[1], arg[2], arg[3], c, cl(reg[ra]), cl(f0, -32, 32), this.pkg.pal(b), cl(f1), this.pkg.pal(u0 & 127));
          break;
        case OP.SLANT_SPEED: {
          const sc = cl(arg[0], 0.1, 3), fid = (u0 >> 8) & 0xFF;
          this.drawSlantSpeed(fid, f0, f1, sc, Math.floor(cl(reg[ra] + 0.5, 0, 199)), this.pkg.pal(b), this.pkg.pal(c));
          break;
        }
        case OP.SINE_SCOPE:
          this.drawSineScope(arg[0], arg[1], arg[2], arg[3], reg[ra], cl(reg[rb], 0, 2), this.pkg.pal(c), this.pkg.pal(u0 & 127));
          break;
        case OP.PWR_CURVE:
          this.drawPwrCurve(arg[0], arg[1], arg[2], arg[3], this.pkg.pal(a), this.pkg.pal(b), this.pkg.pal(c));
          break;
        case OP.ALBUM_OR_KANJI: {
          const fx = arg[0], fy = arg[1], fw = arg[2], fh = arg[3];
          if (a < this.pkg.sprites.length) {
            const sp = this.pkg.sprites[a];
            this.pasteA8(sp.mask, Math.floor(fx + (fw - sp.w) * 0.5), Math.floor(fy + (fh - sp.h) * 0.5), this.pkg.pal(c));
          }
          this.drawPolyRgba([[fx, fy], [fx + fw, fy], [fx + fw, fy + fh], [fx, fy + fh]], null, this.pkg.pal(b), 1.8);
          break;
        }
        case OP.A8_TEXT:
          this.drawA8Text(a, f0, f1, this.pkg.pal(b), c, this.pkg.getStr(u0));
          break;
        case OP.A8_FMT: {
          const val = reg[u0 & 63];
          if (c === FMT.ODO8_ACTIVE || c === FMT.ODO8_NUM) {
            const iv = Math.max(0, Math.floor(val + 0.5));
            const sMain = c === FMT.ODO8_ACTIVE ? iv + ' km' : '' + iv;
            const z = Math.max(0, 8 - ('' + iv).length);
            const mc = this.pkg.pal(b);
            this.drawA8Text(a, f0, f1, mc, 2, sMain);
            if (z > 0) {
              const mw = this.measureText(a, sMain);
              const dc = [mc[0], mc[1], mc[2], Math.floor(mc[3] * (c === FMT.ODO8_ACTIVE ? 0.25 : 0.16))];
              this.drawA8Text(a, f0 - mw, f1, dc, 2, '0'.repeat(z));
            }
          } else {
            this.drawA8Text(a, f0, f1, this.pkg.pal(b), (u0 >> 8) & 3, this.formatVal(c, val));
          }
          break;
        }
        case OP.HOST_DYN_TEXT: {
          let idx = -1;
          if (u0 & 0x40) idx = Math.round(reg[u0 & 63]);
          else if (u0 & 0x80) idx = u0 & 63;
          const subIdx = (u0 & 0x4000) ? Math.round(reg[(u0 >> 8) & 63]) : ((u0 >> 8) & 63);
          const src = this.resolveDynText(a, idx, subIdx);
          const sz = arg[1] > 6 ? Math.floor(arg[1]) : 16;
          const mw = a === DYN.POPUP_LINE1 ? 0 : arg[0];
          this.drawDynText(src, f0, f1, sz, this.pkg.pal(b), c, mw);
          break;
        }
        case OP.SPRITE: {
          if (a < this.pkg.sprites.length) {
            const sp = this.pkg.sprites[a], cc = this.pkg.pal(b);
            const al = c < 64 ? cl(reg[rc]) : cc[3] / 255;
            this.pasteA8(sp.mask, Math.trunc(f0 + this.ofsX), Math.trunc(f1 + this.ofsY), [cc[0], cc[1], cc[2], Math.floor(al * 255)]);
          }
          break;
        }
        case OP.TRANSFORM:
          this.ofsX = a < 64 ? reg[a] : f0;
          this.ofsY = b < 64 ? reg[b] : f1;
          this.alphaMul = c < 64 ? cl(reg[c]) : 1;
          break;
        case OP.HOST_MODAL_BODY: {
          if (a === NTM.HOST_BODY_NAVI_ICON) {
            const ic = c < 64 ? Math.round(reg[c]) : (this.naviActive ? this.naviIcon : 7);
            this.drawNaviIcon(arg[0], arg[1], arg[2], this.pkg.pal(b), ic);
          } else if (a === NTM.HOST_BODY_TB_ICON) {
            const ic = c < 64 ? Math.round(reg[c]) : (u0 & 0xFF);
            if (ic >= 0 && ic < 20) {
              const cc = this.pkg.pal(b);
              const ar = (u0 >> 8) & 0x7F;
              const al = ar < 64 ? cl(reg[ar]) : cc[3] / 255;
              const fx = (u0 & 0x8000) ? arg[0] : f0;
              const fy = (u0 & 0x8000) ? arg[1] : f1;
              if (!this.tbIconCache[ic]) this.tbIconCache[ic] = decodeTbIconMask(ic);
              this.pasteA8(this.tbIconCache[ic], Math.trunc(cl(fx + this.ofsX, -512, 1400)),
                Math.trunc(cl(fy + this.ofsY, -512, 1024)), [cc[0], cc[1], cc[2], Math.round(al * 255)]);
            }
          } else if (a === 0 || a === 1) {
            this.gfx.hostBodyText(a === 0 ? '系统状态正常（宿主实时消息流）' : '右转 350m · 深南大道（宿主蓝牙导航）');
          }
          break;
        }
        case OP.CLIP_RECT: {
          if (a >= 64) { if (clipDepth > 0) { this.gfx.clipPop(); clipDepth--; } }
          else if (clipDepth < 7) {
            const rx0 = Math.max(0, Math.floor(arg[0] + this.ofsX));
            const ry0 = Math.max(0, Math.floor(arg[1] + this.ofsY));
            const rx1 = Math.min(NTM.CANVAS_W, Math.floor(arg[0] + this.ofsX + Math.max(0, arg[2])));
            const ry1 = Math.min(NTM.CANVAS_H, Math.floor(arg[1] + this.ofsY + Math.max(0, arg[3])));
            this.gfx.clipPush(rx0, ry0, Math.max(0, rx1 - rx0), Math.max(0, ry1 - ry0)); clipDepth++;
          }
          break;
        }
        case OP.LINE: {
          const col = this.opColor(a, c, f1);
          const lw = cl(f0 > 0 ? f0 : arg[4], 0.5, 48);
          if (col[3] > 2) this.gfx.polyline([[arg[0] + this.ofsX, arg[1] + this.ofsY], [arg[2] + this.ofsX, arg[3] + this.ofsY]], col, lw, false);
          break;
        }
        case OP.ARC: {
          const col = this.opColor(a, c, f1);
          const rad = cl(arg[2], 0.5, 800);
          const lw = cl(f0 > 0 ? f0 : arg[5], 0.5, 48);
          this.gfx.arc(arg[0] + this.ofsX, arg[1] + this.ofsY, rad, arg[3], arg[4], col, lw, b & 3);
          break;
        }
        case OP.POLY: {
          const ang = cl(arg[4], -1e4, 1e4); arg[4] = 0;
          const voff = u0 & 0xFFFFFF, vcnt = (u0 >> 24) & 0xFF;
          const col = this.opColor(a, c, f1);
          if (vcnt >= 2 && vcnt <= 48 && col[3] > 2) {
            const cx = arg[0] + this.ofsX, cy = arg[1] + this.ofsY;
            const sx = cl(arg[2], -64, 64), sy = cl(arg[3], -64, 64);
            const ca = Math.cos(ang), sa = Math.sin(ang);
            const dv = new DataView(this.pkg.alphaPool.buffer, this.pkg.alphaPool.byteOffset, this.pkg.alphaPool.byteLength);
            const pts = [];
            for (let i = 0; i < vcnt; i++) {
              const xq = dv.getInt16(voff + i * 4, true), yq = dv.getInt16(voff + i * 4 + 2, true);
              const lx = xq * 0.0625 * sx, ly = yq * 0.0625 * sy;
              pts.push([cx + lx * ca - ly * sa, cy + lx * sa + ly * ca]);
            }
            const mode = b & 3;
            if (mode === 0) this.gfx.poly(pts, col, null, 1);
            else this.gfx.polyline(pts, col, cl(f0, 0.5, 48), mode === 1);
          }
          break;
        }
        case OP.PATH: {
          const px0 = arg[0] + this.ofsX, py0 = arg[1] + this.ofsY;
          if (b === 0) this.pathPts = [[px0, py0]];
          else if (b === 1) this.pathPts.push([px0, py0]);
          else if (b === 2 && this.pathPts.length) {
            const s = this.pathPts[this.pathPts.length - 1];
            const ex = arg[2] + this.ofsX, ey = arg[3] + this.ofsY;
            for (let k = 1; k <= 8; k++) {
              const tk = k / 8, it = 1 - tk;
              this.pathPts.push([it * it * s[0] + 2 * it * tk * px0 + tk * tk * ex,
                                 it * it * s[1] + 2 * it * tk * py0 + tk * tk * ey]);
            }
          } else if (b === 3 && this.pathPts.length >= 3) {
            const col = this.opColor(a, c, f1);
            if (col[3] > 2) this.gfx.poly(this.pathPts, col, null, 1);
          } else if (b === 4 && this.pathPts.length >= 2) {
            const col = this.opColor(a, c, f1);
            if (col[3] > 2) this.gfx.polyline(this.pathPts, col, cl(f0, 0.5, 48), (u0 & 1) !== 0);
          }
          break;
        }
        case OP.SPRITE_ROT: this.drawSpriteRot(a, b, c, f0, f1, u0); break;
        case OP.GLOW_GRAD: {
          const mode = c & 3;
          const aEff = (u0 < 64 ? cl(reg[u0]) : (f1 >= 0 ? cl(f1) : 1)) * this.alphaMul;
          const p0 = this.pkg.pal(a), p1 = this.pkg.pal(b);
          const c0 = [p0[0], p0[1], p0[2], Math.round(cl((p0[3] / 255) * aEff) * 255)];
          const c1 = [p1[0], p1[1], p1[2], Math.round(cl((p1[3] / 255) * aEff) * 255)];
          const x = arg[0] + this.ofsX, y = arg[1] + this.ofsY;
          if (mode === 0) this.gfx.radialGlow(x, y, cl(f0 > 0 ? f0 : arg[2], 1, 600), c0);
          else if (mode === 3) this.gfx.rrect(x, y, Math.max(0, arg[2]), Math.max(0, arg[3]), cl(f0, 0, 240), c0, null, 1);
          else this.gfx.linearGrad(x, y, Math.max(0, arg[2]), Math.max(0, arg[3]), c0, c1, mode === 1);
          break;
        }
        case OP.MATH_EX: {
          if (canW) {
            const vb = reg[rb], vc = c < 64 ? reg[rc] : f0, sub = u0 & 15;
            let res = 0;
            if (sub === 0) res = Math.cos(cl(vb * f0 + f1, -1e6, 1e6));
            else if (sub === 1) res = vb > 0 ? Math.sqrt(vb) : 0;
            else if (sub === 2) res = Math.atan2(vb, vc);
            else if (sub === 3) res = Math.abs(vb);
            else if (sub === 4) res = Math.min(vb, vc);
            else if (sub === 5) res = Math.max(vb, vc);
            else if (sub === 6) { const d = Math.abs(vc); res = d > 1e-4 ? vb - Math.floor(vb / d) * d : 0; }
            else if (sub === 7) res = Math.floor(vb);
            else if (sub === 8) { const hv = Math.sin((cl(vb, -1e6, 1e6) + f0) * 12.9898 + 78.233) * 43758.5453; res = hv - Math.floor(hv); }
            else if (sub === 9) { const u = 1 - cl(vb); res = 1 - (u * u) * (u * u); }
            else if (sub === 10) { const u = cl(vb); res = u * u * (3 - 2 * u); }
            else if (sub === NTM.MATH_EXT_REG) {
              const baseId = (u0 >> 8) & 0xFFFF;
              const idxOff = b < 64 ? Math.round(reg[b]) : 0;
              res = this.readExtReg(baseId + idxOff);
            }
            reg[ra] = isFinite(res) ? res : 0;
          }
          break;
        }
        case OP.CALL: {
          if (callStk.length >= 8 || u0 >= opCount) { pc = endOp; nextPc = endOp; break; }
          callStk.push(nextPc); nextPc = startOp + u0;
          break;
        }
        default: break;
      }
      pc = nextPc;
      if (pc >= endOp && op === OP.RET && !callStk.length) break;
    }
    while (clipDepth > 0) { this.gfx.clipPop(); clipDepth--; }
    this.lastOps += executed;
    return fuel > 0;
  }

  renderFrame(telem, dt, opts) {
    this._frameNumber = (this._frameNumber || 0) + 1;
    opts = opts || {};
    // Boot request / skip tokens (rising token value, not level).
    const bootReq = opts.bootRequest !== undefined ? Math.floor(Number(opts.bootRequest) || 0) : this.lastBootRequest;
    if (bootReq !== this.lastBootRequest) {
      this.lastBootRequest = bootReq;
      if (bootReq > 0) {
        this.reset();
        this.bootTime = 0;
        this.bootActive = (this.pkg.flags & NTM.FLAG_HAS_BOOT) ? 1 : 0;
        this.bootCompleted = !this.bootActive;
      }
    }
    const bootSkip = opts.bootSkip !== undefined ? Math.floor(Number(opts.bootSkip) || 0) : this.lastBootSkip;
    if (bootSkip !== this.lastBootSkip) {
      this.lastBootSkip = bootSkip;
      if (bootSkip > 0 && this.bootActive) {
        // Skip straight to cockpit from a clean state so partial boot writes
        // cannot leave visual residue in the cockpit state bank.
        this.reset();
        this.bootActive = 0; this.bootTime = 0; this.bootCompleted = true;
      }
    }
    if (opts.input_event !== undefined) {
      this.inputEvent = Math.floor(Number(opts.input_event) || 0);
      this.inputCount = Math.floor(Number(opts.input_count) || 0);
      this.inputLast = Math.floor(Number(opts.input_last) || 0);
    } else if (this.inputEvent !== 0) {
      this.inputEvent = 0;
    }
    const dock = opts.dock !== undefined ? opts.dock : 2;
    const pop = opts.pop || 0;
    const modalProg = (opts.modal === undefined ? null : opts.modal);
    const cardAnim = opts.cardAnim !== undefined ? opts.cardAnim : 1;
    this.lastOps = 0;
    this.applySettingsOpts(opts, modalProg);
    this.gfx.beginFrame();
    if (opts.powerOff) {
      // 关机：黑屏待机，不执行任何主题程序。
      this.bootActive = 0;
      this.gfx.endFrame();
      return;
    }
    const charging = (telem.charging || 0) >= 0.5;
    let standby = opts.standby;
    if (standby === undefined) {
      const powerOn = opts.powerOn !== undefined ? opts.powerOn : opts.power_on;
      if (telem.standby_charging !== undefined) standby = telem.standby_charging >= 0.5;
      else standby = charging && !powerOn;
    }
    const maybePopup = () => {
      if (this.popupMix > 0.005 && (this.pkg.flags & NTM.FLAG_HAS_POPUP) && this.pkg.progs.has(NTM.PROG_POPUP)) {
        this.execProg(NTM.PROG_POPUP);
      }
    };
    if (charging && standby) {
      this.populateRegs(telem, dt, 0, 0, 0);
      if (this.pkg.flags & NTM.FLAG_HAS_CHARGE) this.execProg(NTM.PROG_CHARGE);
      else this.gfx.hostBodyText('STANDBY / HOST UI PLACEHOLDER');
      maybePopup();
      this.gfx.endFrame();
      return;
    }
    if (modalProg !== null) {
      this.bootActive = 0;
      // Theme lacks this modal program: keep the live cockpit and dock cursor
      // highlight instead of dimming over a blank page.
      if (!this.pkg.progs.has(modalProg)) {
        this.populateRegs(telem, dt, dock, pop, 0);
        this.execProg(NTM.PROG_COCKPIT);
        if (this.pkg.flags & NTM.FLAG_LEFT_MENU) this.execProg(NTM.PROG_LEFT_MENU);
        maybePopup();
        this.gfx.endFrame();
        return;
      }
      this.populateRegs(telem, dt, dock, pop, cardAnim);
      this.execProg(NTM.PROG_COCKPIT);
      this.fillRectAlpha(0, 0, NTM.CANVAS_W, NTM.CANVAS_H, [12, 5, 12, Math.floor(0.65 * cardAnim * 255)]);
      this.execProg(modalProg);
      maybePopup();
      this.gfx.endFrame();
      return;
    }
    if (this.bootActive && (this.pkg.flags & NTM.FLAG_HAS_BOOT)) {
      this.bootTime += dt;
      if (this.bootTime >= NTM.BOOT_MAX_SEC) { this.bootActive = 0; this.bootCompleted = true; }
    }
    this.populateRegs(telem, dt, dock, pop, 0);
    if (this.bootActive && (this.pkg.flags & NTM.FLAG_HAS_BOOT)) {
      this.execProg(NTM.PROG_BOOT);
    } else {
      this.execProg(NTM.PROG_COCKPIT);
      if (this.pkg.flags & NTM.FLAG_LEFT_MENU) this.execProg(NTM.PROG_LEFT_MENU);
      maybePopup();
    }
    this.gfx.endFrame();
  }
}

/* ---------------- Canvas 2D Gfx ---------------- */
class CanvasGfx {
  constructor(canvas) {
    this.canvas = canvas; this.ctx = canvas.getContext('2d');
    this.tintCache = new Map(); this.tintPixels = 0;
  }
  beginFrame() { const c = this.ctx; c.setTransform(1, 0, 0, 1, 0, 0); c.globalAlpha = 1;
    c.globalCompositeOperation = 'source-over'; c.fillStyle = '#000'; c.fillRect(0, 0, NTM.CANVAS_W, NTM.CANVAS_H); }
  endFrame() {}
  clear(col) { const c = this.ctx; c.globalAlpha = 1; c.fillStyle = 'rgb(' + col[0] + ',' + col[1] + ',' + col[2] + ')';
    c.fillRect(0, 0, NTM.CANVAS_W, NTM.CANVAS_H); }
  fillRect(x, y, w, h, col) { const c = this.ctx; c.globalAlpha = 1; c.fillStyle = rgbaCss(col); c.fillRect(x, y, w, h); }
  tinted(mask, col, scan, dy) {
    const phase = scan ? (((dy % 3) + 3) % 3) : -1;
    const key = mask.id + '|' + col[0] + ',' + col[1] + ',' + col[2] + '|' + phase;
    let cv = this.tintCache.get(key);
    if (cv) return cv;
    cv = document.createElement('canvas'); cv.width = mask.w; cv.height = mask.h;
    const cx = cv.getContext('2d');
    const img = cx.createImageData(mask.w, mask.h);
    const d = img.data, dark = [(col[0] * 184) >> 8, (col[1] * 184) >> 8, (col[2] * 184) >> 8];
    for (let y = 0; y < mask.h; y++) {
      const useDark = scan && ((phase + y) % 3 === 0);
      const r = useDark ? dark[0] : col[0], g = useDark ? dark[1] : col[1], b = useDark ? dark[2] : col[2];
      for (let x = 0; x < mask.w; x++) {
        const i = y * mask.w + x, o = i * 4;
        d[o] = r; d[o + 1] = g; d[o + 2] = b; d[o + 3] = mask.data[i];
      }
    }
    cx.putImageData(img, 0, 0);
    if (this.tintPixels + mask.w * mask.h > 12 * 1024 * 1024 || this.tintCache.size >= 2000) {
      for (const old of this.tintCache.values()) old.width = 0;
      this.tintCache.clear(); this.tintPixels = 0;
    }
    this.tintPixels += mask.w * mask.h;
    this.tintCache.set(key, cv);
    return cv;
  }
  pasteMask(mask, dx, dy, col, scan) {
    const c = this.ctx; c.globalAlpha = col[3] / 255;
    c.drawImage(this.tinted(mask, col, scan, dy), dx, dy); c.globalAlpha = 1;
  }
  pasteMaskScaled(mask, dx, dy, dw, dh, col, scan) {
    const c = this.ctx; c.globalAlpha = col[3] / 255; c.imageSmoothingEnabled = true;
    c.drawImage(this.tinted(mask, col, scan, dy), dx, dy, dw, dh); c.globalAlpha = 1;
  }
  path(pts) { const c = this.ctx; c.beginPath(); c.moveTo(pts[0][0], pts[0][1]);
    for (let i = 1; i < pts.length; i++) c.lineTo(pts[i][0], pts[i][1]); }
  poly(pts, fill, stroke, lw) {
    if (pts.length < 2) return;
    const c = this.ctx; this.path(pts); c.closePath();
    if (fill) { c.fillStyle = rgbaCss(fill); c.fill(); }
    if (stroke) { c.strokeStyle = rgbaCss(stroke); c.lineWidth = Math.max(1, Math.round(lw)); c.lineJoin = 'round'; c.stroke(); }
  }
  polyline(pts, col, lw, closed) {
    if (pts.length < 2 || col[3] <= 2) return;
    const c = this.ctx; this.path(pts); if (closed) c.closePath();
    c.strokeStyle = rgbaCss(col); c.lineWidth = Math.max(1, Math.round(lw));
    c.lineJoin = 'round'; c.lineCap = 'round'; c.stroke();
  }
  arc(cx, cy, rad, a0, a1, col, lw, mode) {
    if (col[3] <= 2 || rad <= 0.5) return;
    const c = this.ctx;
    if (mode === 3) { c.beginPath(); c.arc(cx, cy, rad, 0, Math.PI * 2); c.fillStyle = rgbaCss(col); c.fill(); return; }
    const sweep = a1 - a0; if (Math.abs(sweep) < 0.05) return;
    const nseg = cl(Math.floor(Math.abs(sweep) / 4) + 1, 8, 1024);
    const pts = [];
    for (let i = 0; i <= nseg; i++) {
      const ang = (a0 + sweep * (i / nseg)) * Math.PI / 180;
      pts.push([cx + rad * Math.cos(ang), cy + rad * Math.sin(ang)]);
    }
    this.polyline(pts, col, lw, false);
  }
  rrect(x, y, w, h, rad, fill, stroke, lw) {
    if (w <= 0 || h <= 0) return;
    const c = this.ctx, rr = Math.max(0, Math.min(rad, w / 2, h / 2));
    c.beginPath();
    if (c.roundRect) c.roundRect(x, y, w, h, rr);
    else { c.rect(x, y, w, h); }
    if (fill) { c.fillStyle = rgbaCss(fill); c.fill(); }
    if (stroke) { c.strokeStyle = rgbaCss(stroke); c.lineWidth = Math.max(1, Math.round(lw)); c.stroke(); }
  }
  radialGlow(cx, cy, rad, col) {
    if (rad <= 1 || col[3] <= 2) return;
    const c = this.ctx, a = col[3] / 255;
    const g = c.createRadialGradient(cx, cy, 0, cx, cy, rad);
    const s = t => 'rgba(' + col[0] + ',' + col[1] + ',' + col[2] + ',' + (a * t) + ')';
    g.addColorStop(0, s(1)); g.addColorStop(0.5, s(0.56)); g.addColorStop(0.8, s(0.13)); g.addColorStop(1, s(0));
    c.save(); c.globalCompositeOperation = 'lighter'; c.fillStyle = g;
    c.beginPath(); c.arc(cx, cy, rad, 0, Math.PI * 2); c.fill(); c.restore();
  }
  linearGrad(x, y, w, h, c0, c1, vertical) {
    if (w <= 0 || h <= 0) return;
    const c = this.ctx;
    const g = vertical ? c.createLinearGradient(0, y, 0, y + h) : c.createLinearGradient(x, 0, x + w, 0);
    g.addColorStop(0, rgbaCss(c0)); g.addColorStop(1, rgbaCss(c1));
    c.fillStyle = g; c.fillRect(x, y, w, h);
  }
  spriteRot(mask, cx, cy, ang, sx, sy, pivX, pivY, col) {
    const c = this.ctx;
    const ox = mask.w * 0.5 + pivX, oy = mask.h * 0.5 + pivY;
    const ca = Math.cos(ang), sa = Math.sin(ang);
    c.save(); c.globalAlpha = col[3] / 255; c.imageSmoothingEnabled = true;
    c.translate(cx, cy); c.transform(ca * sx, sa * sx, -sa * sy, ca * sy, 0, 0);
    c.drawImage(this.tinted(mask, col, false, 0), -ox, -oy);
    c.restore(); c.globalAlpha = 1;
  }
  measureDynText(text, size) {
    const c = this.ctx;
    c.font = '700 ' + size + 'px "PingFang SC","Microsoft YaHei","Noto Sans SC",sans-serif';
    return c.measureText(text).width;
  }
  dynText(text, x, y, size, col, align, maxW) {
    const c = this.ctx;
    c.font = '700 ' + size + 'px "PingFang SC","Microsoft YaHei","Noto Sans SC",sans-serif';
    let s = text;
    if (maxW > 12 && c.measureText(s).width > maxW) {
      let lo = 0, hi = s.length;
      while (lo < hi) { const mid = (lo + hi + 1) >> 1;
        if (c.measureText(s.slice(0, mid) + '...').width <= maxW) lo = mid; else hi = mid - 1; }
      s = lo > 0 ? s.slice(0, lo) + '...' : '...';
    }
    c.textAlign = align === 0 ? 'left' : (align === 1 ? 'center' : 'right');
    c.textBaseline = 'middle'; c.fillStyle = rgbaCss(col);
    c.fillText(s, x, y);
  }
  naviIcon(cx, cy, size, col, icon) {
    const c = this.ctx;
    const sz = cl(size > 0 ? size : 52, 12, 200), r = sz * 0.44;
    const lw = Math.max(1, Math.round(sz >= 40 ? 4.4 : 2.2)), hd = r * 0.62;
    c.strokeStyle = rgbaCss(col); c.fillStyle = rgbaCss(col); c.lineWidth = lw;
    c.lineJoin = 'round'; c.lineCap = 'round';
    const chev = (tx, ty, dx, dy) => {
      const bx = tx - dx * hd, by = ty - dy * hd, px = -dy * hd * 0.78, py = dx * hd * 0.78;
      c.beginPath(); c.moveTo(bx + px, by + py); c.lineTo(tx, ty); c.lineTo(bx - px, by - py); c.stroke();
    };
    if ([8, 11, 12, 13, 14].includes(icon)) {
      c.lineWidth = Math.max(1, Math.floor(lw * 0.75));
      c.beginPath(); c.arc(cx, cy, r * 0.72, 0, Math.PI * 2); c.stroke();
      c.beginPath(); c.arc(cx, cy, r * 0.34, 0, Math.PI * 2); c.fill();
    } else if ([9, 10, 15, 16].includes(icon)) {
      c.beginPath(); c.arc(cx, cy + r * 0.14, r * 0.44, 0, Math.PI * 2); c.stroke();
      c.beginPath(); c.moveTo(cx, cy - r * 0.30); c.lineTo(cx, cy - r * 0.84); c.stroke();
      chev(cx, cy - r * 0.84, 0, -1);
    } else if ([6, 17].includes(icon)) {
      const sx = icon === 6 ? 1 : -1;
      c.beginPath(); c.moveTo(cx + sx * r * 0.42, cy + r * 0.86); c.lineTo(cx + sx * r * 0.42, cy - r * 0.25);
      for (let k = 1; k <= 8; k++) {
        const ang = (sx > 0 ? 0 : Math.PI) + (sx > 0 ? -Math.PI : Math.PI) * (k / 8);
        c.lineTo(cx + r * 0.42 * Math.cos(ang), cy - r * 0.25 + r * 0.42 * Math.sin(ang));
      }
      c.lineTo(cx - sx * r * 0.42, cy + r * 0.56); c.stroke();
      chev(cx - sx * r * 0.42, cy + r * 0.64, 0, 1);
    } else {
      const segs = [[10,29,10,-3,-27,-3,-64,0],[-10,29,-10,-3,27,-3,64,0],[10,29,10,4,-22,-27,-45,-45],
        [-10,29,-10,4,22,-27,45,-45],[10,29,10,-14,-22,17,-45,45],[-10,29,-10,-14,22,17,45,45],[0,29,0,0,0,-27,0,-64]];
      const row = icon === 20 ? 0 : (icon === 21 ? 1 : (icon >= 0 && icon <= 5 ? icon : 6));
      const g = segs[row], sc = r / 32;
      c.beginPath(); c.moveTo(cx + g[0] * sc, cy + g[1] * sc);
      c.lineTo(cx + g[2] * sc, cy + g[3] * sc); c.lineTo(cx + g[4] * sc, cy + g[5] * sc); c.stroke();
      chev(cx + g[4] * sc, cy + g[5] * sc, g[6] / 64, g[7] / 64);
    }
  }
  hostBodyText(text) {
    const c = this.ctx;
    c.font = '700 18px "PingFang SC","Microsoft YaHei","Noto Sans SC",sans-serif';
    c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillStyle = 'rgb(238,229,214)';
    c.fillText(text, 427, 226);
  }
  clipPush(x, y, w, h) { const c = this.ctx; c.save(); c.beginPath(); c.rect(x, y, w, h); c.clip(); }
  clipPop() { this.ctx.restore(); }
}

/* ---------------- Recording Gfx (headless tests) ---------------- */
class RecordingGfx {
  constructor() { this.counts = {}; this.seqHash = 2166136261; this.frames = 0; this.maskKinds = {}; }
  _rec(name, sig) {
    this.counts[name] = (this.counts[name] || 0) + 1;
    let h = this.seqHash;
    const s = name + ':' + sig;
    for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619); }
    this.seqHash = h >>> 0;
  }
  _c(col) { return col ? col.join(',') : '-'; }
  beginFrame() { this.frames++; }
  endFrame() {}
  clear(col) { this._rec('clear', this._c(col)); }
  fillRect(x, y, w, h, col) { this._rec('fillRect', [x, y, w, h, this._c(col)].join('|')); }
  pasteMask(mask, dx, dy, col, scan) { this.maskKinds[mask.kind] = (this.maskKinds[mask.kind] || 0) + 1;
    this._rec('pasteMask', [mask.id, dx, dy, this._c(col), scan ? 1 : 0].join('|')); }
  pasteMaskScaled(mask, dx, dy, dw, dh, col, scan) { this.maskKinds[mask.kind] = (this.maskKinds[mask.kind] || 0) + 1;
    this._rec('pasteMaskScaled', [mask.id, dx, dy, dw, dh, this._c(col), scan ? 1 : 0].join('|')); }
  poly(pts, fill, stroke, lw, tag) { this._rec('poly', pts.length + '|' + this._c(fill) + '|' + this._c(stroke)); if (tag) this.counts['poly:' + tag] = (this.counts['poly:' + tag] || 0) + 1; }
  polyline(pts, col, lw, closed, tag) { this._rec('polyline', pts.length + '|' + this._c(col)); if (tag) this.counts['polyline:' + tag] = (this.counts['polyline:' + tag] || 0) + 1; }
  arc(cx, cy, r, a0, a1, col, lw, mode) { this._rec('arc', [Math.round(cx), Math.round(cy), Math.round(r), mode].join('|')); }
  rrect(x, y, w, h, rad, fill, stroke, lw) { this._rec('rrect', [Math.round(x), Math.round(y), Math.round(w), Math.round(h)].join('|')); }
  radialGlow(cx, cy, r, col) { this._rec('radialGlow', [Math.round(cx), Math.round(cy), Math.round(r)].join('|')); }
  linearGrad(x, y, w, h, c0, c1, v) { this._rec('linearGrad', [Math.round(x), Math.round(y), Math.round(w), Math.round(h), v ? 1 : 0].join('|')); }
  spriteRot(mask, cx, cy, ang, sx, sy, px, py, col) { this.maskKinds[mask.kind] = (this.maskKinds[mask.kind] || 0) + 1;
    this._rec('spriteRot', [mask.id, Math.round(cx), Math.round(cy)].join('|')); }
  dynText(text, x, y, size, col, align, maxW) { this._rec('dynText', text); }
  naviIcon(cx, cy, size, col, icon) { this._rec('naviIcon', icon); }
  hostBodyText(text) { this._rec('hostBodyText', text); }
  clipPush(x, y, w, h) { this._rec('clipPush', [x, y, w, h].join('|')); }
  clipPop() { this._rec('clipPop', ''); }
}

const NTMVM = { NtmPackage, NtmVM, CanvasGfx, RecordingGfx, NTM, OP, EXT, DYN, FMT, cl, fmtCallElapsed, setSettingsCatalog, probeDockLayout };
if (typeof module !== 'undefined' && module.exports) module.exports = NTMVM;
if (typeof window !== 'undefined') window.NTMVM = NTMVM;
