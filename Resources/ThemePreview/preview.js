// Loaded in a private WKContentWorld. Theme bytes are VM input, never script.
(() => {
  'use strict';
  const { NtmPackage, NtmVM, CanvasGfx, NTM } = window.NTMVM;
  let vm, controls, frame, previous, elapsed = 0;
  const screen = document.getElementById('screen');

  function crc32(data) {
    let n = -1;
    for (const byte of data) {
      n ^= byte;
      for (let i = 0; i < 8; i++) n = (n >>> 1) ^ ((n & 1) ? 0xedb88320 : 0);
    }
    return ~n >>> 0;
  }

  function start(base64, state) {
    const raw = atob(base64);
    const bytes = Uint8Array.from(raw, c => c.charCodeAt(0));
    const header = new DataView(bytes.buffer, 0, 128);
    const word = offset => header.getUint32(offset, true);
    if (word(0) !== NTM.MAGIC || word(4) !== 0x10080 || word(8) !== bytes.length ||
        word(20) !== 854 + (480 << 16)) throw new Error('需要 854 × 480 的 NTM1 主题');
    const copy = bytes.slice(0, 128);
    copy.fill(0, 16, 20);
    if (crc32(copy) !== word(16) || crc32(bytes.subarray(128)) !== word(12))
      throw new Error('主题校验失败，请重新选择文件');
    const pkg = new NtmPackage(bytes);
    const has = id => pkg.progs.has(id) && pkg.progs.get(id)[1] > 0;
    if (!has(NTM.PROG_COCKPIT)) throw new Error('主题缺少主仪表程序');
    vm = new NtmVM(pkg, new CanvasGfx(screen));
    update(state);
    return {boot: !!(pkg.flags & NTM.FLAG_HAS_BOOT) && has(NTM.PROG_BOOT),
            charge: !!(pkg.flags & NTM.FLAG_HAS_CHARGE) && has(NTM.PROG_CHARGE)};
  }

  function draw(dt) {
    elapsed += dt;
    const {speed, battery, gear, charge, boot} = controls;
    const [id, raw, factor] = {
      P:[0,0,0], R:[3,3,.5], H:[0,0,0], A:[1,1,.25], E:[2,0,.55],
      C:[3,1,1], F:[4,2,1.35], D:[3,3,1], S:[4,4,1.35], X1:[5,5,1.1], X2:[6,6,1.25]
    }[gear];
    const watts = speed ? (300 + speed * 36 + speed * speed * .35) * factor + (id >= 5 ? 800 : 0) : 0;
    vm.renderFrame({
      time_s: elapsed, speed, gear_id:id, gear_raw:raw, hill_hold:+(gear === 'H'),
      reverse_state:+(gear === 'R'), nitro_act:+(gear === 'X2'), ready:+(id > 0),
      bat_pct:battery, range_km:battery * .54, power_w:Math.min(8000, watts),
      charging:+charge, charge_rem_min:charge ? (100 - battery) * 1.5 : -1,
      ind_ble_conn:1, ind_gps_bars:3, ind_weather_valid:1, msg_visible:0
    }, dt, {bootRequest:boot, standby:charge, powerOn:!charge});
  }

  function tick(now) {
    const dt = (now - previous) / 1000;
    if (dt >= .031) {
      previous = now;
      try { draw(Math.min(.05, dt)); }
      catch (_) {
        vm = null;
        document.body.textContent = '渲染中断，请关闭后重新选择主题。';
        return;
      }
    }
    frame = requestAnimationFrame(tick);
  }

  function update(state) {
    if (!vm) throw new Error('预览已中断');
    cancelAnimationFrame(frame);
    controls = state;
    draw(1 / 30);
    previous = performance.now();
    if (state.playing) frame = requestAnimationFrame(tick);
    return true;
  }

  window.preview = {start, update};
})();
