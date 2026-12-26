// BMW iD6 R7 RunMS RAW charging artwork from the local firmware project.
// Resource bytes here are fixed, bundled inputs. They are independent of NTM1.
(() => {
  'use strict';

  // A synchronous, bounded reader for the two bundled raw DEFLATE streams.
  // Both use dynamic Huffman blocks. iOS 15 WebKit has no DecompressionStream.
  // No package or user input reaches this reader.
  function unpack(data, size) {
    const src = atob(data), out = new Uint8Array(size);
    let bit = 0, pos = 0;
    function check(ok) {
      if (!ok) throw new Error('BMW 充电预览资源异常');
    }
    function read(n) {
      check(bit + n <= src.length * 8);
      const i = bit >>> 3, shift = bit & 7;
      bit += n;
      const word = src.charCodeAt(i) | (src.charCodeAt(i + 1) << 8) | (src.charCodeAt(i + 2) << 16);
      return (word >>> shift) & ((1 << n) - 1);
    }
    function tree(lengths) {
      const max = Math.max(...lengths);
      check(max > 0 && max <= 15);
      const table = new Uint16Array(2 << max);
      let code = 0;
      for (let n = 1; n <= max; n++) {
        code *= 2;
        for (let i = 0; i < lengths.length; i++) {
          if (lengths[i] !== n) continue;
          check(code < (1 << n));
          table[(1 << n) + code++] = i + 1;
        }
      }
      return () => {
        let prefix = 1;
        for (let i = 0; i < max; i++) {
          prefix = (prefix << 1) | read(1);
          if (table[prefix]) return table[prefix] - 1;
        }
        check(false);
      };
    }
    const order = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15];
    const base = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258];
    let final;
    do {
      final = read(1);
      check(read(2) === 2);
      const count = 257 + read(5), total = count + 1 + read(5), n = 4 + read(4);
      const alphabet = new Uint8Array(19);
      for (let i = 0; i < n; i++) alphabet[order[i]] = read(3);
      const next = tree(alphabet), lengths = [];
      while (lengths.length < total) {
        const k = next();
        if (k < 16) { lengths.push(k); continue; }
        check(k !== 16 || lengths.length > 0);
        const value = k === 16 ? lengths[lengths.length - 1] : 0;
        const run = k === 18 ? 11 + read(7) : 3 + read(k === 17 ? 3 : 2);
        check(lengths.length + run <= total);
        for (let i = 0; i < run; i++) lengths.push(value);
      }
      const literal = tree(lengths.slice(0, count)), distance = tree(lengths.slice(count));
      for (;;) {
        const sym = literal();
        if (sym === 256) break;
        check(pos < size && sym <= 285);
        if (sym < 256) { out[pos++] = sym; continue; }
        const k = sym - 257;
        const length = base[k] + (k < 8 || k === 28 ? 0 : read((k >> 2) - 1));
        const d = distance(), extra = (d >> 1) - 1;
        check(d < 30);
        const back = d < 4 ? d + 1 : 1 + ((2 + (d & 1)) << extra) + read(extra);
        check(pos >= back && pos + length <= size);
        for (let i = 0; i < length; i++, pos++) out[pos] = out[pos - back];
      }
    } while (!final);
    check(pos === size && Math.ceil(bit / 8) === src.length);
    return out;
  }

  // Firmware-owned iD6 R7 charging screen. The NTM has no charge program.
  // Port of raw22/twin/face.c. Draw in palette indices first, matching
  // the instrument's integer division, Q14 arcs, font masks and row padding.
  window.makeID6Charge = function(ctx, crc32) {
    const base = unpack(CHG, 1024 + 856 * 480);
    const font = unpack(FONT, 173409);
    if (crc32(base) !== 0xd13058aa || crc32(font) !== 0x68fe88ae)
      throw new Error('BMW 充电预览资源校验失败');
    const pixels = new Uint8Array(856 * 480);
    const image = ctx.createImageData(854, 480);
    const trig = Array.from({length: 360}, (_, i) => Math.round(16384 * Math.sin(i * Math.PI / 180)));

    function stamp(id, x, y) {
      const [off, w, h] = glyphs[id];
      x -= w >> 1;
      y -= h >> 1;
      if (x < 0 || y < 0 || x + w > 854 || y + h > 480) return;
      for (let j = 0; j < h; j++) {
        const row = (y + j) * 856 + x;
        for (let i = 0; i < w; i++) {
          const ink = font[off + j * w + i];
          // The R7 build defines BLACK using the first pixel of DASH.
          if (ink !== 140 && ink !== 144 && ink !== 150) pixels[row + i] = ink;
        }
      }
    }

    // The charging page only uses nonnegative integer fields.
    function number(x, y, size, value, suffix) {
      const ids = Array.from(String(value), digit => size * 15 + Number(digit));
      if (suffix !== undefined) ids.push(suffix);
      x -= ids.reduce((sum, id) => sum + glyphs[id][1], 0) >> 1;
      for (const id of ids) {
        const width = glyphs[id][1];
        stamp(id, x + (width >> 1), y);
        x += width;
      }
    }

    function line(x, y, x1, y1, ink) {
      const dx = x1 - x, dy = y1 - y, ax = Math.abs(dx), ay = Math.abs(dy);
      const steps = Math.max(ax, ay);
      if (!steps) return;
      for (let i = 0; i <= steps; i++) {
        const col = x + Math.trunc(dx * i / steps), row = y + Math.trunc(dy * i / steps);
        const offset = row * 856 + col, stride = ay >= ax ? 1 : 856;
        pixels[offset - stride] = pixels[offset] = pixels[offset + stride] = ink;
      }
    }

    function curve(x, percent, ink) {
      const end = Math.floor(272 * percent / 100);
      for (let i = 0; i < end; i++) {
        const a = (224 + i) % 360;
        for (let r = 141; r <= 149; r++) {
          line(x + ((trig[a] * r) >> 14), 256 - ((trig[(a + 90) % 360] * r) >> 14),
               x + ((trig[(a + 1) % 360] * r) >> 14), 256 - ((trig[(a + 91) % 360] * r) >> 14), ink);
        }
      }
    }

    return (soc, minutes, range) => {
      pixels.set(base.subarray(1024));
      const full = soc === 100;
      if (Number.isInteger(soc) && soc >= 0 && soc <= 100) {
        curve(213, soc, 146);
        number(213, 257, 4, soc, 28);
        for (let y = 0; y < Math.floor(88 * soc / 100); y++) {
          const start = (286 - y) * 856 + 403;
          pixels.fill(146, start, start + 49);
        }
      }
      stamp(full ? GL.charged : GL.charging, 427, 329);
      if (Number.isInteger(range) && range >= 0 && range < 10000) {
        stamp(GL.mileage, 159, 390);
        number(230, 390, 1, range, GL.km);
      }
      if (!full && Number.isInteger(minutes) && minutes > 0 && minutes < 65535) {
        curve(641, Math.min(100, Math.floor(minutes * 100 / 250)), 147);
        number(641, 257, 4, minutes);
        stamp(GL.mins, 641, 333);
      } else {
        stamp(full ? GL.charged : GL.wait, 641, 256);
      }
      const rgba = image.data;
      let dest = 0;
      for (let y = 0; y < 480; y++) {
        for (let x = 0; x < 854; x++) {
          const color = pixels[y * 856 + x] * 4;
          rgba[dest++] = base[color + 2];
          rgba[dest++] = base[color + 1];
          rgba[dest++] = base[color];
          rgba[dest++] = 255;
        }
      }
      ctx.putImageData(image, 0, 0);
    };
  };

  // Only the entries used by the charging scene in raw22/twin/assets.h.
  const GL = {km: 121, charging: 126, charged: 127, mins: 130, mileage: 131, wait: 133};
  const glyphs = {
    15: [3318, 13, 25],
    16: [3643, 13, 25],
    17: [3968, 13, 25],
    18: [4293, 13, 25],
    19: [4618, 13, 25],
    20: [4943, 13, 25],
    21: [5268, 13, 25],
    22: [5593, 13, 25],
    23: [5918, 13, 25],
    24: [6243, 13, 25],
    28: [7343, 19, 25],
    60: [27362, 38, 70],
    61: [30022, 38, 70],
    62: [32682, 38, 70],
    63: [35342, 38, 70],
    64: [38002, 38, 70],
    65: [40662, 38, 70],
    66: [43322, 38, 70],
    67: [45982, 38, 70],
    68: [48642, 38, 70],
    69: [51302, 38, 70],
    121: [147244, 26, 22],
    126: [151080, 59, 25],
    127: [152555, 59, 25],
    130: [157897, 36, 23],
    131: [158725, 36, 23],
    133: [161713, 74, 24],
  };

  // raw22/CHG (raw DEFLATE), SHA-256 9cc602ac6049e24fb106f0449f7e74bbd7f005eeda5b5b48f80890548a0828bf
  const CHG = `7L1tbCTZeh4mjdjd0+xi7bbuZUnVPdSQ09z00kPRSFt2oEiA2m5HNBOpAqVgwdr0DyfoKDHouOOAQOJobcqAFCRwOh+wESdGECRwEGfv2LF2ezPO7Kyh6+GG
mdGuZ3ZnOBuFgxHmcsleWSImbFJXzDUid85XVZ1TdU7Vqc9ukn0aNeRwml/z9PM+7/u87zn1/53/3mh0+np0evRy9O0H/2j0v/2P/+XoP/vlvzz6K//eL462
On9m9Ff+7E+M/h3zp0Z/9l/5Y6Ofbf6J0U//+B8Z/cy/+IdG/8KPvj36+Z+qjYwfXxz9xOri6Gd+7IdGf/xHf3j0E29rox+rzY/WFn9o9M8vlke3K78wWq5o
o5o+P7r1w98cLWjfHP2hG98Y1fVvjN4C16IG3q+UR/+crowW598cLc0rox/55pujm9+cG934xpujyg++MVr4hjqq/uDcaOEHZ0d6+Q1wgb+/qY5+GFw/BC79
Dfj+3Kjyxtzoh8ClwbcquObA++D6Brj0NxXwb6WRriojDVzz6CqNvgne/vAc+Lc58D64NKUEng8u8FZ/4zp47uxofq44mldmwcdmRz8IrjJ6//romyXwtlQc
lcHbMnj7Jrh+sHR99I1Z8Hb2+uhN8PZN8PYN9H5h9EYRPLcI/g6uN4vg79cLIxW8r4L3VfD+HLiU6/B5efD3PPg7eFsAb8GlFODHcuD9HHg/NyqhtzMjJQ/e
z8+MZsFVyv/AqJQD7+dy4IJvf2BUBG+L8O0MvK6NroO/Xwd/vz4DL/D3H7g2KoD3C+D9PLgKPwDeBx/Lg7d58DaH3v/+Ue4aeHsNvv3+0Qy4rn3/94++//u+
b/R94PqJ2mj0a+fmaPTpvzmCq/b3RujjcP3BH/zB6Hvf+95o9L3fH52fn4/+2f/73dEfgNfcP/3u2eh7v3c6+t7Zyej3h69Hr1+/Hv3e698dnRz/zmj4u789
Ov7tr0dHR0ej3zk6GP3d/+fPjf6X3/m3R//H7/zC6L3v/tzo77z++dH/9NoY/dpv/+nRV69+a/Rb+785+r+fPxv95hefjZ58+hujjz75jdHug2+Pfv3Xf300
+o3/dvSP/uH90f17/2D0Dz78YPTB3/9fR6NvfTr66b87Gv3x/+F49MWd/330rW99a3Tnvb8zuve3vzX68G/97dHot3519M9e/gr4fX5l9Ptf/vLod//xL41G
//jfHf2TT/+j0f/8f/386J/+n39t9DsP/tLoO3//l0f/8AH4mf7evzb6W//N3xz9zb/x10f/1X/xn48+/K//4qj3N1qj//RX/vvRf/If/+ror/7VXx79yvYv
jX7pL/2Ho81//1dHf+HP//nRv/Fv/YXRz/zCXxz9d+/+3OgX/3Jj9B/84r86+jN/bnX0r7/zC6M//XM/NzJ/9qdH/7L51uiX/5Q++qM/q4/+pT/5p0bNZnP0
J37qJ0c/8eM/Ofpjf/THRn/4D/+R0Z/8yR8Zrf3o4ujtt94arS6XRzd+5NZooaqP5ue10Q//0NyoDPgxB17/RfDau17MjWZmZkbXAJbXAIYQo950Tdd0Jby+
7/um/wfTNV1TXk3XdE15NV3TNeXVdE3XdE15NV3TNeXVdE3XlFfTNV3TNeXVdE3XlFfTNV1TXk3XdE3XlFfTNV1TXk3XdE15NV3TNV1TXk3XdE15NV3TNeXV
dE3XdE15NV3TNeXVdE3XlFfTFWptoyvNR8++pmvKq+marimvpishjdpmrijL+Xxf/ZquKa+uHuei5Ic9zzVdU15dAU2arMXVtSkfp7ya+hdTv2LKq6vFke3J
1iqvbk01a8qry8O13jj54/Bouqa8mvD87fKsqYZNeTXVqJi8mXJnyqupTo1Tt6ZryqsxatMl4dGUS1NeTfUpe/9juqa8mmpVVO5M+TPlVQbcma5pnjjl1ZRj
Uy5NeTWJ9VQq613mSvOx7bnS49x0TXkVU6d6Vz0HnK4pryYvz0tfp8S6NeXblFfTWmqqX1NeTfmzLVc3vYuuLNe2fQXq2pRvU15NtWqqV1NeTTyHsqyf3s1E
t7Y9Vzb115RvU15NgEYl57tn4KtP+TTlVcoaJeDBu2OpoVKrv2Ly8+pybapXY9Kq9PrDY9StqWZdWV4l6/1NgN+XnGYlr1dXl2tXVq/S1Chpvz0NHkr7Fe9O
+8VTXiXFoqutS9F4mgwXrxbPrrpejXteKTndCqVT0/mmKa8mxf+7Ypol5Gd8rk15Nc0GL63fvp2yX+Hh01SvrrpOcbhydeqpLOqty58jXhm9Ssv/u9C+RsB8
0/ZUs6a8SrCm4vIko7XFXDIP5/nj4eLUH7yKejXtAyeb7037xFeTV1F4lAVXBPqzha4k17v2JdS2idKvy8mzqV5N/Yz0/fWpXl0OHsWvqRLlC0erktcpsXal
q1lJ8G+qV1dKpdL0LyR9iS2fK1s/Iym/4mp4hJeEV1Fqqu1U9MnDi0ldHm6moV9Raq0pry6zWqVRS/loVDJ5YYBnkXyvK6lqa6pXl9YDvCo65eVi0vyLw73L
wrNLpVfxesHJcm1ieZYkjxKfyZ3q1UXkUbI5XTTOdNEV+OhSb0UX/Tyfx5Z9ReNesvXWFeHZpdGr1GqqeDXU1kTmhEl4FknXWlO9usB6tZ1InheHNyH0SvZK
Xq8YzRqDVk316sLrVOL6lNLqut6mq2ER+l5J6dfUt7gQXEpFo6R44KNB41hCbctIv6L2tS4mz6Z6FUOv0tCpLnN1A95uRc/zkvYstmPmfZfLa79wvBpHTRWG
PV0/rZqExdUtSV4m5nOE1avtKa8mXKfizC/F0acAv6IbO08M9DEy9i+u9l79C8Ur+Zrq3aQ0KmwdNTm6FJ6X4equeNr1buh88WJx7MrpVRzeXUm9isIhF2+u
oDd4YXiV5WxFGP5M9Sr+fpOpXl3kuiqWRsXVpcvhW8TWrnevSp11IXgVoa56N1qPN5hDl0KbIvEvbZ/wUunWBdOrRGoqac4loFWTy72o/eGwPEqirzXVqzHP
VsSuqaZa5cu/NP34S9XPuli+xYRplEebLlXul1KvOHZPa6pXY6mrElSpS8ebhHnnz7WUZ98nm2OXWq+icG6qVynq1dWpsy6fXm2nWFNN9aqbWq11uXzBS+Vb
ROVZ5B7wFeNRNxXt2r6MZ8tMJK9kuRRzf0eQV96dapSsVyjgXCzdutB11kXQq1R7VbL76btXNScMO5eRvl5tT/Vq8nzAoJxvWk8lXG9F9uGnejUJdVXY/YvT
PnBKuV9YPkXZMzL5ddZE8SrNusq/phq/Rm2iK+4Df52JnMuIudfkgunWpdGryHXVVK8i69VWMnoVtZ811aupXkXVqU2fa7J0K2lv8GL3sy60b8HnmYLWsXI5
fItNhn/s3y9WrcVbFFaX67zpCeFVLJ16DVah8PTp05k+XB988D5cH6C/PH36rADW69c+HMqIHxwdymJxtGyMuaIMVmpkP35yODZxehWqrlLVvb29e3fB+vDD
ft+LVP9D8E/37t376KP79z/+OHd4qE7s3NJmbO9iTBomO9cUFqsj9SJXWRPBq/B1laoe5n7zo48ADPcQUACpmZmZfD5/fHxcKpWO4VKOj1++LBQAmAipnZ0H
M5+AJ704GqgZ8sejU+Nanposq75WPKyG4frHU72KXFcBmHbu37+PkXr2rABhaYC1tlbnrLW1VfiPyuvDw/0ZuJ4+ewYC58vBafYatZlVPtgdQ/7HrbWSwmrq
W6RRWVE6BXD6GCO1t1dQjgFCAI/aYrVaEa9qtbpYg7CtNl4fHR3lAVR7ObAKpdNU9WnyF8O/pFeyWB2fhvA1xs+xC6RX6n5uZmYHQgVQUhBKAKRKiIUgWwMR
UR0Ucrn9/Rcv8ofHSjZ6tTmOnJCT+21mUmelg5WiTPUqWSdQVWFisAOQygGYVgFK1VAosZABxFYbaqn0AiT5+ZcvB6+volZx/cJEdCpdrC6G934RfPahirPt
ndxrBUQ+n8CnooWbIvh9cb4Bo+FQOX4Jrd3CQL1S+WB6dZeaBlaLLqymPnt8n0LNv0BAEZyqXICUYhH9lxfRwljh9/GHEXTcYLjWOFVeFw7hUvUY7Im02vaV
5GOTuaJzLgKpXuxnhVVlwmusyfbZh/k8AarRqNcXPSAhjCA65XLVZ5URdAQzN171eqPx+vUhhuu7SddRF8aziK1batZYVSfZaR8bryR6VkMbKE/wU1Xwfw8w
UtVqiAWzjiJETHXnGWsErqMjNTx/YmiV9OMdc9N8Bz0i6FYGmqWOBavJVaxJ8C0CScUk6QQm1Yl6i/Bhr5r9sBd+BhUREWAMXjDLUNUjuNTKpNVS73CuSfLc
VXmsqkKsahRWVWmsbkx9izAeIGbVvgqBYnFCkY8NbTRSizZGNfqDLFo4HBYKLF5VG65jNbl6SqAmbfvyWWbA8v1k53sI9SwZ7VKjY7UYHytFncg6axL1ikjV
/usGk1Kg2Fem0AFxjll1/HAW+Qi1cGy0cAN4Fek8A9TGjaZ6NABLnWStSlGzwtZbanpY1WSxGk71SsZVt8KfC6gCFfusqOdCirdYtHBkpOIhKKeZUAjhUhWE
1jAR9y+gjhJolim/IuhU6LpLpFnqxGA11St/dlGsYjMKkqOzsc+BBDxN0+a9S9M08E80ct5Y6AqFiwAtdYDgylCjWH/c3HR8CvLW/di0rgR8imjehTpJWJ1e
cZ/dt7JCrHoBMnUq/IGUougk6TRWMOrpOgCkLLEgbDqFFhsLEVxs9g7BKg1pHkXRpsAaSkarDM8jVKUlqWdh+GaxapKwOp0kzZokn/3Ui5RqpelOJmHlECDo
yaHEIAZiIhsNUSwkcFFJBkwxSnCdpqxVbU9/WKhQ7wiVK6mesB+POFoViFUtGazqdZduibC6sj67T2VlaZVjKsFWouqJfeB/Wa+ER8mFmO7BCsIF8ncmxUBg
nUpzSL5+ktMqSqGclZxmcesuKZ6pE4vVldYrDrtO809nZvIMUiT8wbqXin2VSiyYnAWSeSoSLmLVKtOBEKA1JMxKtQdMee58a8I/B7RoZSbrr4vrLVUGq9qY
sNKumG+xHahVEKmqHf4KVvhDWOHoBxL0cqILJBo4H7SwIjmGk7wDtI4V5fRURp9CaZOJLubh5pHMYpnGfL22fUXTMIF+qROOlaZNQpU1EXqVf8bGPypTd5Qq
Zj4hzjMqdgZv1VoUWjAOKsrxsRa3ppLRLFApmaBeCvAsBLr1DuBS0v46R7MuAFb61fLZRXo1eOaKfyBztjN1GP1AnNLTAcoKhZW6KxKyaJ2CMKhom4lqlkev
WC7JLzfHouuVRL7ojxXmVUZY1Xyw0sdeY43dZ0cm4FFjreZGanHRjn6VNIEikZATBxXHbzqF09VajNml0DNLUtzy6paYR5sx/QorBfRitTiBWOlXwbfwqa1w
sk4hRblKGKv0gWLydyYO2mitVU+JZEXRJ9P7MD0KZSKeCNYG8xBwzOBmiJ7vLalhXv5dKKz08Z7YNF69GjwFUDlpBUCqzGbq0kDBfr2u19xL17UQaYnmRELk
5zpogaJYU16/VvWodVQA/zg1VYg8UFKxhPmelF5lgJUeFasqD6vvXg29EriARzRSKl1V1euaFEjgv7bZAA+wWp4HWuBfGzVNk8FMo7Gic3eI1mtV1etuvoTT
KpdOIRYZASrFXyLdQlzzePBc3QrhD6pJYtXkY9VKGKtKc3yu4Bh9iwHqLdpphYJzdbujGBj+5ue1Wg2gIb+arZoeiJg3DjoJhq6qbsnizi6F5JrL6fPnFj8b
ZL9CmLxPaqbpgmJVvby+he++xcNG3Uaq6PTq4SzZfFDgg3EPRbkwWKF4CMJhYPbOi4MgDEKwTsPpU8ASapXskpQsM1DDxEuNi1VjbFiNq5OVaX1FcQwFQNtZ
wsk65SrN++PEA8KwHs4iH+EuXQ9K3m28yoo151lba0G0KjHnbX30yq1VPnxyaRbb2wqjV0H+ekpYGZlgdePy6lWPbwPaAdBK1iVcJahTgrhH8QpcjVYAViAa
NvxiIRMHnQQDh8FqUnolrKvCLH6llZheXXCsblxmvWLZBXPAfTtbx8m6BFLzngzdiXhmVXVeMkq/rzh/U3UqJroR0zXf5N3Gy0Zrce2Gpg5Pq7I1VZBvwXf+
4rPKiOpbuOotVYhVPQCrlhCruh9WZuJY3RjDaU2p8kpQWw1cAdDpgfjk6vM1mKPz8wn4KroxK8KqeMMHK5DDiyOhRvdIlKJqh8HT02GVPzcRanE7VMxatx7O
2kAXePDywo1wNZaQe3bueHQZsKpnX2Nl3xdGhoW6agfAsoRWsdHPinymMnQQaR04MRhi5ejFQct5lqbwcGuKXiFoHs2Kg3YYrK1WhsNTLbiWkvDYzdhZoMi7
kMj7zCC9UicEq1Z0rNaqACv98uvVEG7dtvogVgAkecW8qPh1Rz/yupmj8gnzoMHHavWAejWrisnDqtVsaD49EntehoTBar0BT27V2xG1yvAwiqdWLp1yL69m
eR14v30lgr0mNO/Uy4NV9bLplcu3YHJAlK0HdBYBUO7oR/3PU3F21jETaKza1VnqSYrKKgXjOmmB3Uc7DOKSWE/cY/dK0brwEahZphEy93OtIw5Wi/JYGROF
VSXbTlZqvBLMrgOoXq9VaWuJYMWXd1embrSqCvVq0RkYND5WGgOoTr2qlbrhyt81sd1k79a3JqcXVfW1JqtPlI9uBpPJV6eCdWtjQzijaxCtlNGuIy9W1YSw
mguP1Q1JrGocrNYgVtnOuGejVz3HXs9ZeYXdsxcbS7onmzBN8L9tx1bzgLzTaXfoBbFiPtCxsDowHW3Ri5ZmOLVWU/ffR+KEwSra7KPG8djNoMqK8Sw23L6F
Nw+M57W71gsqB8wQK/jvcli1wmKVZY2VpV4N6byC6oPw0wo2U7exUhTqFTDkIcXjVYegNaQ4oCjWq5vilSAO0h0Sxc4v4Nx0Va6W8plX52Z+6+EUa0MmKwyj
WWpSWJmpYdUKjdXqJdErdn8ITtdrJK9AAVDsLNGukhN5Yarg5BMWDN2O67AgiBX7EfgcGjOUZ2jOHDmdv3P7JPM4DJLMHZfENbSJ7jREPcWdA4zgWYg5xXUu
pP0LW7vGiVU3Pay0zGqsVHjFra3odF2h9i7yAiAb/xpKkzpy6KDBIoWw6vhi1aF4ZeeEjQNqf4ahsJql+VZZdn6xdnpcKg396yn/5fYmoi8qN1z3mRsU6Rez
EseKRqsbjFUnLaxOs6qxMtMrAFVOsaCyJ8y4AdCJfyT6zWpU7qc1vPjY97XFC2JF/dVz32D0+aZG5RlakY2DvNx93uqPVKvlopW46yVILAm9CphXNxLzLQKn
3YPrrUMeVvXIWHUnCKvTjDpZWenVPnIsrHTdN1vXnPhHsFLpmooX9xikgrCyswwKK9xdMQJyd9TTdyfuw8FANTlnKUntTPQ46fEW62eEOB+D4VuOcpfGgdVW
mlgNL7hesX2rfacKJun6okisOJl6g879nOjnQkiMFZ9jFGLgG2C9YXN3v/6IlbjX4SnGxwF+hSG7GyQGsyT3j/if7UloNSlYdf2wMqNhpWQyLZg4r7i11b5T
BYPf0Sdbn6816B6wlalbfjYHqy7n0dnqmt6PblnP90ZCVbHzOAqrZk3j9kcWmb5jDYB1dBxu7zxdW6W15BWL5VsuAlatyFh1AVbtLhfFtLBSsqix0tWrnkWr
HRsqkK5bE2aaMFkHEGv5unM0sl6ls4mtJBaDWUN3zpmo5zUHL10wOb1IJe4ArKOjkqCe8s0H6apqPZ5arTOehUweKNCs3OXH6jgDTzALvcrt7ByuLhKoqrZn
68krNEerjKN+P+9gxWbpbC7uin+cy6NZHqw61Pkt+X5/QMVBjT+FhhJ3C6xVRCwjglytp6tXYRULqBXAqpEOVltBOHmw2koLqwurV1R1pc7s7BTISHRREfuA
VgAk+d+z/t0qhZR09Ou6roBnU/k7GVG728/RdVaz5nlNVWy0SEW82IA3ktbCnP9s11apMGsjJKusnzwsVi0OVl05rLqJYUXVWdJYVdKusBLlFa+2Und2Pi4Q
z5ZUwdx0nXGWwH9WCQRBT/xzx7woi4mH3jgIQmCJxoo3gaHZUVApkuYIAKugSTOKZIBB9Lgd+JBgl+F7chOzPFhVx45VNyWsvptyjZWWz25xDEAFIuAiEwE5
89BUtm71FPf6fV1SqUT+BS//E0dChJfe7+dID9LRLF3gNTlgLa4qhUJBM0PbFmnlgRuh80DTQFitTQBWWxlg9d10FSttvUJQVd2e7bwnW296fCUYBD1YxYx/
gv4khRUMgVZv355F82buVBTEHm51DYJ1Gkat/DmF9ChoBSpWKL2Sxarl4RUXq61ksHLxLTGsvnux9IrtW+V27pMIqBYUUSfErqwMo0HdIC3X72vi+MfUv6Fy
Cn5MxE/ScAjEs+mm2bQzd92buFtRkIAFouDLo2RdiwSywBCKFQ6rVniswnEsdaxS7Qwnxitu3yp3/74VAZ2dBrpQrFpzioMVnHTOd+hMPZ1l5Ylo5e3dQGQg
W5y5654oePxSglgbErMVEkrFaNZtiQmMYFqFxErhY9W9OFil2cdKob5yFAtChd0ltWBPmVUEG3dgVvH2gW5bgN0uCIKnycU/VwzkRtZTEAJRkkFaMQdrVFWs
86wmiFcZg7XYOM7nD5P0AuP6FmH0apKx2hJi1ZHESuNhdXQR5pg45wQe3v+IWBZqQRWZSzWmslJnKWf9db+/n1yeHoAfWiAEvqawmmUm0cSJu0rAWgVgHQcQ
ytaqjUTUKrjKsiYG/X+uAsCqccmxqnmwSu9eIwnrFc0uSKtGzZWva9x03ZovAxWw6vRAtkAQHHJrqgQxouPhELw48NdHcKEjGRi05rlR0E4vao3jFy9Kkh77
RkzPQoZVhFHB3kUhClazGKvu+LDqxsTqOLVJwUR4xT3T9vAjBipuBHT7gO12dej0gbdUKPUB2HT4jw7/4/7YgRCoUn4TOiOQwcodBkEUZPL2WuNwf7/kX10J
1jm6VtZXbq/cPg/5gJ+zAj77nHwdPsf8aDU2rAQ4ZYXVcVr3x0pNrw4/urdHpqKFEVB3+7UUTmjlCmYq8U+wF8gs5Bkv16mK7f3fuiBvJ72RehCxkFpl7lsE
6FVBAittIrDqSmFlyGN1fMH0qnDPhqooioBWui7EKggfV9zr0DtN2d3E8nHQ8ps6bl4Jo2CN7ubXG4X93DC0WtkeBVCe20CBwl8rQV6GuMJKDit5rfJi5WCY
EFYtKaxOL4BeUey6d+9eq+7q3Gv8TkhTWXWQ4nTs5WNfR3CF1S0rDnYcuFYVuz8yL8jbCVhqLpdTfV32IA8wypLpZol+qInBqpsAVmYbYcUtsrhYnU5mX5h/
v5C9e3cL/hFwvmFHQKXkiYBifITxTnYxMTEgDlpYsd2ReUHe7oD1kk+qBuBUYx1fuBayKirrcR7jQX2ddVxtwYf1/RpCxYqL1VYQVt3IWHUywKqQShcrHb0q
AKhWUY9REUXAJuUtlRRPth7aV2JjXye2XjlxEJ0eqdAZhm8UrK4Ncr85EM9YpKFWSLEi6tUYsOoyOHUYvMLWWQlgNbFzTG7FKty9SxpXaA8PLwI26Xy9MTuU
ztZj65VkDLRKYoTVsNigsfJGwRq1x6faGOztDWSrKxGTwtRWkizjMisTrDqTjVUKMxdpzDEBqJ5i11Yp8COgbiFFamBdFWXrsvFOzLOuRO4n1C2CFjqJnUZL
45wEaYNVa+T39tQQvoU9PxF3+XkX/NmLGFhtSWMVKicM6VtEwmqRxep0AueYONXV3bsfYnsJte45c2b2/h3HXAqsrBKJfSFjIZ1dsFi5JtB0dvCirj579owh
1rph+RVsfeVfWy37Ps7RJa6x1u1+lvU9oeO+zjruLFbVK4rVaeIVVgp69ezDD/N2M4Q3Z6ZbfXuT9ZZC5eqha2K5OCjymjpt3yhYcRtNz569kK2ukM4kt9YF
7iC3wnoaiFVTAqut5LEKzi+2EsQqfwH0qgCgwnPR1vnDggjIx8onAkqttuuS41ug19SRjIJWPXz09OkRq1YiTgnqqWXJh6ePFeS8g5/GyQKTx6pzMbGaSL2i
uVX4sJ8nCbuCTx1xbY0j+bpR14QRMFXfNggjbyykbFx4G8E6LwrOW+co4LR9sXE089SVCW4EMCvhJeFcvJTDygjAausyYDVJfWFe56rf7xOorJNSWajsfF0t
VtxYCeOfT8RrU3d2ES77eSGxw5gxUbBSVLlRcN4abrfq4f2ZTyxK0XVVw+5bOdUVp65C69byrVs+F36Sp8paceosqotFf39LsVLAKkCb0saqGxmrhLtYCdVX
dne40O/jhB3aS1Xv0XNWBIT7DIp1QboeqFedTGMgXRPXi6qgN2KdqUV2+NRff/Jgn9arwEyQv5Z9rvB6xWSB+SCsWh6sOmGx6mSsV9GxSnZOMK5euTtXACqc
sFtz0SxUpBeCp8zU2VULq4B83V+t5FZQHBTrFYXV22ibD783Ym3HUknafvjgwSHechVmLwiprbBaBeiVo1iCPpbIc7dpRWNVSwKrzoXF6ijROcEE9IpmV78/
QyXsEKoKr3NPLFtF80bAKL5Fm84H2asTCSNOHMRoaWSbDzcK4rPqrHq41sg92Hlt+RYhpyusTNBZt1xv7RV+AoNoVjSsgurgzoXFKtH7OUbmFXcu8GW/X6qz
vXvGiWm4eoxtcSfEDx/puOcbD0XICbsjXqepWfOk7U4vv67s7OSs8oqqrbBnh69zQW11S34Jqiynl3Ub9bIabsHKS2JlurHaCoFVOz2suiLVioxVkhVWonr1
sv+BlVmUeb37mmunQUdyHjoAt3i1sLhPIsrbEV4ErZrHaKpZaTvILj7++BDuuBJOAwao1S37oh/LzLUsrrTEM+6IVgSrqi9WRlJYtScSqyqD1STMMW17Fev1
Bx/kG+wEp8bZw2OwaiXIKHyYlMzyxc6/ny+Mgta8NM4uFhu5j3deb/izie0/2ZVVmEX4dS6eG/Qy6zhxrLqTgtVWZKzUCdIrilsz77+PZ2IgVMhf0ng7Ttm8
QiJbj1cDy8ZDYe7OjYI2WuydlypMZwRngoK6at1Pq4g3IcsqP3eQ511sbHxCY7UYBStJ36IdLxcMg9VWXKz2x94X5lVX+ffff0FGzciNKOq8c1I1Tm0li08a
ixcJBXGQzduHBmcHsdXLtwzcBw8OXX0rzkQg4MU507MKv6wq69yawnDNC66vMLOCU6y4WB0ldtpFgnr1/vukeQ9tW0/vfp7kFerBUJyvy+tV8nmFhF4xUXB4
UCb5xTynl18mPtP+Jw/C7bKC/LoVUq9uBVRZXr2SwMoIwEper7LCais2Vp+Mf47Jo1cgBJacLNDTuWpYmYVWVCXy9fRy9ai4ubBSi5qVXdR4nRF8W5j6609m
9j3VFfYCV1gP0NKraMvx3z16xfEwpljxsfpkP6kKK7G+cP594i/Z+3gq/N59uzqrUEhthaiFE8fLi5PQtXBFQWW26lTENc+4NDRwic80M6PKuIDLtFZFyQNv
L4vnMFyKlf/gg3w9HFbdCFh1xoBVNwZWqwCr4Tj7wry5wE8+6OPzUu2zR+a9k2bYXmoqZHxJLv6FQ8ikrliZuxc1ujeiNFHezpk+myc+E2rl67XGzMwL3L9i
qqsVoFZogYqI8tRvxVmO9w6+KlkrK65ZQVhfzfT7jaoui1WY2io8myLgJa1Z4bCqIKwSqrDi61XP6gjnaX+J7YZQEdCe3gxdWaVSDUtixHeanHuazXN2pBKf
SX369ChAr6h9H9GZtex8lYDZi3xMrLYuM1aD8epVzzPGTtohyF9y7+NpsjMxbTuz4HbuI+V+OObxHnFQC+xj8abPiM+kFoBe6dWV/NOn3rOXVixBcfQqplrd
YmYGab1asRzBFaxXAKsVJFdBWLUprLqJYmUKsTIj54RxsYKnXbx4+nTsekWzC8iVUqe6jKy/VOOwqusf/7Kpg0U4BcRBujXC6eVbPhPqOOpoP6pXrfD5m/Su
kPh5oDMzaPkW9D5HSq6Oa7oeAautS44Vs3d4O+t9Ihy1ArR6uWbvOIAZu8bphriwih//qEgXvGT0SyoOQqw6LqzYzghs5VdxOQxev/XBsz31fAVIh7XObbmK
5QH688tRLHbhLBD8XGPBygzEqj02rNDe4Wd7iZyAm8y+xsKH5PQR+5QEb+eq6c4BL1oM9PRGCFr4cFXmaFVyhILVGNnby3OrKzK75Mys34rvWyy7Zpo8FVYe
YFXT/bAyLj5W3RhYvRzbvkbPrqsPyYmp3FkzcgZxPu/KLBKMgWZCetWWi4FUFDTNfN7bGSE+UwWUw7oOMsG9PRXVOY5ipapXt0R6BX6G/F2AlQ7l6tJjtRUG
K9u62HMJVi9bvaKzwQ/v3iXde85cIPGXBv1+bujp3QfFPzlfyVX9unIJaf8iKA66zlHAp0CCtGqA8wvNO3umHqjgJVw7L+QKsIe0sn7bPcNE+xa3kvQtlqGP
T88ykZMF796910DVVTBWqdRWAqzMhLHq8rDa88MKD7bXGi+pk6Uz7AtzeleFu/cKbPee4y8pT/v9u0dO755FKVz8k457vvEwVhwkWB3d7fefvub4THh7T0Up
6vqCXlNzOZXWqhXYYVomnLqV/LK4dU46WU5xlwdY1cCPpCtKRYxVLlGs2hcCK9u6yHHvMbKdvV7du3fPlitPZqHb3RAQ2fv5lv+OUxazkPEvIKeQiIM0SkF5
O/hrqwB/JW4rH52gAIh1AK2LKhQspFfMzO050itnf9WtRBXLrVd47gJgtVIDtKocxMaq68aqkwBWZnJYsSVWK++P1SKZv11sFBzBynCfCOdMi3v3XNUV07x3
uiGDb/f7Owr3/vYdb/7ni81Xn31JwfF1k7zz1WdfsECxzzO/+g69fDALztvBW2Wm3//2wOmMMD6TXocDMhUVCtYCJVjnK6RrdZ6QW+GvWMusXkGsiFyR3lUw
VltbEtlfo46WeV63Fvig8apOOPT541c0DufPmb+/qsE/tSdPNHP2yXP8sevz3lrLfWtTDladiFg5Uxc8wQrPrwT2idz76KOGPWzm7t4zu+N0kF/0C9Lxz2d9
eec9J+59eedb5yZ57z2WV64PvHeHWu9JZu6iOAjFKqczDu48u9Eb+7eAWNUVEATJ/JLNrXO5PPAadwWz6tyeZsKsQpp176P7K9BKUQ4qiFVerFpSWHnyike7
aL3atVexbT7ZfbSAY+HD3eeMRj3efdi0/wKepptvFK+DTy8+B59YnAVU2314YhYfOus5+DoPd5n1MECztsJghXZiWYJ1mPU+Ed6dGT+6z1RXTPdeazL74zro
9zuNoVXm+RlcX9x5D709g4T6DHBkaH723pc0jare50FefWaJ1WfwqX75RoBmnaLXHdvKZ3wmvcYVLHrGQkqtovCK7RI7viDEqrZgVVeAWYlh5eXVddP4HLz2
y+g/HvAKwzL7HK3Hu7tP8HuAQ+BpjzSaMw+BXIE/565TH3sMkHqMKQb+Ca3HUlhtebAyeFg5pzMBwdrX4vaw4u8TuX//YzRwy5MrdtYMarQK7YuSOAoGsouR
nDt3vsKqBOjzrTtfIF4Nv3zvxC1N5Hmh9UocA49hEawyw2eu2bN5XGEhwdKBYOULZN4W65W0bxFLr5BmWR777RWA1UoVyVXVI1e+WHWDsJqfvV5+svvw5hxY
gF7gzxr4KoBmj1Dssnn1ate1YD74BaCNi1dmEUoeoSB8cx18tSdogQ88xu89TxQrSrD2D8fuB8LzNpjqSuPOmjndkHw/390K8NZ9nCUuX74DOIV5dQf++9di
XiWjVwCxXD+/RZ+h0PKMyCygPQhQsBZ0IFj5vDpuvSrc/9iWK5QHJofVLHj1w9zvjVevwNvnr15dR/8rrx6esHp1/TFYgEOfPibrOvzo84egmirv7s5B3pGE
o7j7BE593Hy4+4jUWZ+6OflpRKy840w65hURrGE+r4/DD6S59fHODitX865TEuwJTqt5P2hG1SqsV1/Y+d0Q80X/ygTofevOZ18SMmFeeZ7nJpsPp3ziIDmr
rjmgh8/s2TNX1l6rVnCFVVk5zB9SvkXavGJZRXyLnY936OqqVksOqyZQEVBDtV/Rr3nABVL42rxCBsXD3cfgTfkx+VjxlVmbhUL02PoDeRZvoCHFz2HG+DmK
f5/i3BF8i1fw7RPMKwnNcmNl8rFyBAtgleXcLad3dbizc0hVV6xv22BunIS7IVG0ivZm37vzpe1HNBFfztCHhoQzn33H4pX7edUvPavieE6BmsXjl4dXzQYr
WECvgGAtgFUDQXC4Qk9ZSPaCo+oVPdeE9arw8QyUqwUgVzrQK1au4mJVBxXWCeIVzNAe7n5qFh+B9bxOSiJUEyETsAF0BxLnOUoCDZjxPW+x+eEbNgdnnWwR
6NVz+P7zXevtp8lhxVZYp27BCs2vuPtEDh98gnpXtlx5u/dK1ZTYcyWnVybQq/fgunMH//kVZtRnQ1wyARqd37nzTxCvPM+741lDiRk0X5/JQauqYLR0+i7y
OBMEgrWgL60U88UoehV3uh3rFeLVzMzKzQUkVxUkV97WVVSsrhPuPHq1+8h4/PhN+JpHVHlccxdTC0DZioBd5dmHMPEDugUY+XgWVVIPnwMpA+8NTfjVHhFa
PQFPmAU/1+Pd55+DBb7udfj2+e7jBLGiK6waEKyjbPXKrVgznwRVVw3lQGm1hTuEXTEwcL6CUze99dmdO19AqXoLyJPx1p07JyAKep93/vVXrFp99bUR0NMP
yAed2bMW+CUbnk6+LVi6JVgR9AqsM/w4I2/Dz+HibzszcwjlakFcXdFYbW2F0CvbuQO8agAWAF6Zc8+fP9p93HgFF8gL4RugQzVo531quRQPG4Zp1J+AzwP/
bV/sPik/3n0FXuSmie0L+GUf7n4OKq+HOsRJp/VKC1UPB2HF9rA4gpWNXpF1NIPP+FZFcgUz9rpSVNuuPVehtcrKBLH18Nmd96D5QOqm5mefVb+y/MAzIEOC
533F8zKEOWAQp7bsqc62WlTqvHIY6xUQLMirlUKhyO5lFKnV1wf7IdbB13K+BZQr6FqUOXKl0Vh1wmOlXb8OOAQqHopXqDP12FNf2cbfw0fQ6kOez5PPGVMC
fO4s+BIPoeIVP939HPLriWlcv34d1VdPnqD6Cvy1mRxWULAWHcEqFAZZ7RPhnRk4M3O0Jqiu5p2Mva0NiVx5uiGdILVyz7y46yYQ70yj2TBagFct8OGvv7xz
5y2jZYDngT+hgLWMBnke4BUgGXjClw7XAufQfPN2Ug0PNbsabjbdgqXrZVxhFQsFiTnbs/3+tZCrv38mMStI5IpUV9VaHKw40e/x7uePdp/78sqAlc2r5+Ax
ezL76pXRerz7aQvgAxIyg+UVeOarXcjAWRPyyoS548KuZ+kJYsVUWGsAq1gnXcTTKyBXat2aDOT0Qzz+UhJ69d4XX3wBsjzw5xcWN7587zvEZ38PNokNlAd6
nyfSKzOGXm1tuethl2DVqhX9APWGh4XCMFCviqFZhZhVDNQreDAUMtmJXCWN1ePdJw933wS8gn65j16BCgsWWNBQN8qvEJcNUCp9uvsKPvvRLkgaP8WdrofF
h3Mm5tX87vPzGnHmYdVG1nlIrLo+WFkVVgEngoXCdzPbJ+LRqxdP86tVfnXl7t7zTqCT9AJN4SgS1iED6NZnll599d4XwxbSK/Z5rYT0yu8EBe+EDOxh6bpe
LANe6eeDwiBIrw4QS2bC5IEziIkHQT3i/NP8WzqqrnTdVV0JsQqpV8YsYMMjkLQ1KF41LF4ZWK8MY3Z3dx7I0a7RIo/zh7tPAK8e4sIJfK6B9cqsm4RXJiqv
UJ8YPOURHtV4Hh8rV4XlnHnWGFCJYAR+xZq7HT59dlQntw9xt+81T5eRHwFdk2YSvgWlQ198cUJ06CsD8AqlfYbx2XeqhuF+niHSqxCaxZ8TtOphUyBYIBO0
nAsiWD5qBVl1ENb6O4DMKvr7FsqzZwMsV6quQxnVeHPsgViJs3bAKzRh8QgURqbDq1ePab1C3ALMMBCvDEN7A96JC7z/xqe7T3Z3H9r1FdIr07R5xRvWeBgL
K9MrWNTpt3WtUKhmMXfLq64Gz/bwxG3Re8Z3g+4zdrwZu8xUIG8/gVNfwdjX+uLLYQtI1XtNpFdfffYF+K5QnVrgeeBd8Dw8CAGfZ3yNbECQFWI/8GvJvT6u
SVzvPW3ZfqO7wqogwYKVzfnBwcDXXT8DBLk/DO+pD+8DOp75+u1Hz56dI7kqws3CrGsRhJVMZgFKoM+xpOzufv78yfNXmFdgQS4BXmFtgu42yONasGEF3r++
+xD8+Wj3UQvWV8+vA+ECGeGn8JnPoVkIPpfh1UM8zQG+AsgaH5phpqZtT1CIlY73YVnDTIVSjAor1rkxe3sDy7Vw7+XRmcTCZ9+pZG1lr7NhFU8ENi2aGSeA
KAbQq89g7GsZwzt3TgxjOKwi3+JOE92cED4PDujS6zOWUVH1KrjC0nUyfTt7cGDp1S0eu/YBPYZRmlVDQMh9X70CWFmuRbXCk6u4WGG9ap/gbO4LMrYOxKfB
+BYGbFfNGiQP/GL3kWG8sbv7CvkWGsgQi/OvkG8BM8LHuluvHpnD3d0y+HKv2gdR9MoXKzLRiQVrrXR4OCY/cLC352y/d8kVmTZjM3ZfvQqxL9gwv76DJ/2g
I9ECfwDRAn9+hhbI/d5qkcU87xxvvyL11Xe+89W5wVOscDGwy6mGGyyvoGAdQMFaGh4czPvpVd+nTgpIBQEj/fSquLe3sgRdyQOvXAViJdFl1BYewtf/yedQ
durEQNfgX+ANFAyiV62Whioo8M4BmiIE+tRqAVWrAb16dR2I2GNtDpqEresoKXwIdO/5c9j5+uL5HOZVmfDKfB5er4KwIhuH8YZ87fCwmqEfSHELhMBGlTo2
NVp1FdK3wKvpqM7Z+Z073wKYfU0JkUUr6LDbz+PNWwRyqt0O2DNn2UzM5JnOOheVil4sYueiOOvjW3wtJEfwApT062MBrJYt18IlV5Gwcq9P0TQF2i4Ch5Oe
4NmKR7vXcRyEvELZBHoeZJjlmr9qAfZ93oK8Aj/FqzKsoQAHH4IscO6Ra7aJ0itIz0dJY0VOuigWkXNRKpYymLv1VlenudygbsvVore6aimrJGPv+ldXsrWV
afVAjNbwy2+hOaXPvtOqf/ned+B3G36JLYovvmPLVYt+3tm3POtM8jwFv72OTG6xqngmz7AjWD6AYlEdFotDsV4B0ZmJyqsZsdSB76cCrKqWXEHfIgRWXRms
wOv807JpvrH7OXKSGo/hMLpRPCFV1UOkUWCd7D45we8Vnzx69Ojxq3qrcf3TN1qtx5BXYJUfPoTPuL47C/4fXz0H5dancM7w0actzKv5hw/L5uOHUM+uc2Nh
x98V9MOK7EXFh9/WtWKxGvmcixh+YCmXw6OBwupKOVDqgRl7N4pekVwd1VOGARIZUhNzlu3mkoU8KdFJGL56xZ1rp7P2OviFPXt7oGDd1JfQzMXSSrE4K9ar
fU6RJLu4n7ts6dUgl0NpIJQrnWsGBmNF80tYBzfI/2WjxWB18qZG0HrL8i8MD04MVhoHq9pJ2cbqpp4CVuT+ImTmomgLVqZ+YC5XWrNvIMLyysrY4Q8vkbHL
65XVAxGySG5h7Pj8CtIrbx+fZO0ojHCdCygRZOZiFvJKNGuROK9svQJyhUYDi5BX7KzFFCvPWYJk5qJUVLLyAyl2neb2S8ysBTdjb6nMbHRCeJHYFxoxRrek
NUs8L8028tWW49/Osy0s6FygRFDDiWCGvIJyVc7tO2ngEuNaRMKqHY5bMbGS51QkrGjBYmYuQFF8I+V9+Jzu1fH+C7yhUTRr4du78u2GiPkUO/p5cZOOg34+
k8tlajZqdCK4pDstLJgIRtCcOHp169Zgf992LWAeSGPVaFwUrIT8Cjd34ZmPqXmm2snMRdEjWKnWV2SG6cXxGnEDXaOB8013QyTBGMioVaQYaPHJSFCv3H2R
pkuw9CWdbG8sFUvZ6hVUrHy+RHaILOlVprzCE7c2rSYXKyNsPSyNFS1Y8/Rh7at2IpihH6i9yB/X+c0rTaJ35dsNEWHUSjIG+kXB0Hpl90VwctFsMIJ186Zu
JYJLw2JxPmu9KgNe2c0rmAfScgXrqwuBlREfqy4HK5dgkRaW5QjeyMIPpLPB43zeSQNdroUoBIrwandCx7+EckAOUhK1ML8vQk/IuBJBlAmiRHAJJIJzGfNq
uZTPoxmmOa8byGaBE46VVH4RGivGuagw24YHAyXNfY282cB8/tjZecXcoXYeO0wmDZZ8xi7I15ONfu5IKJdl+MwJevLABj0pXbvpOILVucx5dQvIFXIt5uYW
gFwt0QZYA+mVLFaStVW6WMVllzcPbMwLHEFloEScEYxcX+VfHgvcQM90dGDGfrH0StAXYSdkXIJ1cwlUWDgR1IqD+Yz1Kp9XsBu4BFnlSgOvEFbCfVg1z8wF
cQQHgxvZ1lfKy4LVFEazFhpnOlpq2kzOYZo4veJMSjMFFsMrrbYEEsEFyxHMmldKvrC8pEG5QuVVlUkDebwKgVUWtZVUPRxOr8QFlkbtwloEiWA9m/rKnrkt
KPZsoJ9cSUybSTIrah8kSt7u59369EXYTJBOBJegXuFEcBkkF9nyqlhQlnEaiPXK5VrQWHUTxMpIBSsjnM8uhZXbEbR2YVUbVCKYwr5G3j2vCgo9G6i73UBV
rTsxMJ6/RCJgwGqyj6bzfuS8PZxi2UGwrqqowLpJJYJQr/QFkAhqZ1VtMBCcuRSXV4LTmgBWS2dnIA1cQHq1wPCqYWPVCY9VxNqq6fsIwsqQxKoji5WPIwgS
wQzqK8e/eF04PK3zZwPx7z5UDhS1HjFjz0SvWj79/Ih6BX6rlloCvzjOBKlZpuoSVCyYCGpL2uzsfJZ6pRQKwyXsBiK9otPA5hQr3Mj37MJCiSDkVT3Nc87c
iqUeHjJbROY5zauhonPODAzvMMkgROkUvWzdilRjha6wwO+jK0PiWzCOYHXJcgTPFm7Nzs5x9eosHb0CvFpeAHpF3MAqM2tB8sAoWLUjYdUUY9WKgZUZAyt2
7ox2BKuM0074lWZ9NTh8vebcoVEwG8g4TPL9EH4mKBv/QuUUvv1Gyazd8QSZcph1LhaqMBPEvKoqs3NZ6hUohbEbCNNAxmWH5VWTUwqLdvRcJKza/j0st3Xh
aWFZTntJybK+Ojx8TQ9bBLmBkvMwQrXyx0ZuBWFnSPm4fl1HGyq4cwXoFZUIakivFg7KQDhgIuhRK7Ri6xVc/uXV0tI87QYCwYIv1YuHlREDq62u1xFs0AXW
or1ruK6XSpH2YEWrr0AaqNUoN1ATn5UQqR8SMQZGqIPlY2BQBGT2omJmeRxBPHIhLLDi54Gi8urMcgOrlMtO5MpI1LmNjlUrKlYBjmAwVlxHEI9cAF69nd28
BVNeLQpnA63BGNkcMHx11UwqBoavsLrC035MgwiW4wieoDxwASSCZ6jAKmenV4BXtxbO7O7VElNeNew8MH2sWkliZSSEVZvTwqLuhVVtlEqnWfiBZKvwoYq3
NJaRa1FhZwP5/fvoETCwF9L041eQbhlinEw5n4k5O4HOBGuM075kjzLxCqxkfAuf8qpYRq7FApMGNvFvPilYNQNzDL5mxcJKUGCVrQJLza6+Yssr705ha97M
12GK17niodPgPtzI+Xfzg/PBwBlB0xKsc0ev5pFewQ4Wt8BKUK/cikWVVwuwvDo5sX6oc0avrCPMU8CKh5YEVv7R0EwEK96MoMZ0sNwFVjr1FVo3nPLK1b3S
RMMWAnYFx8DgfF0iF8woBlpoIWJtsE77UtXqYEFelc6y8tmHh4e4ezWHu1fzrMtukOM4E8TKmDisfO4u4mSC84IOVqm0mpVeqUdHdnlV5W+9ktjNE1uvePGP
XYIoGGr6LFQMJLQieeC5XWCdnGC9Ih2sUqmclV4ph4e3qO7V0omtV9o5nA5k88ALglUrMay4M4JMB6ukaGnqFe1dlI5UxCtYXi16yivedp54GXv0XLAZhlOG
EarXKN7Zg3/qJuW0n5xoaOLC6mDNKZw7x6XiWwwOlVu4vEK8WrCzQJgG4iwQ/J5XFysnE2QLLHLubXVVVdQIHSwJXnl3Xx0dqX7dq4aqB88GBvtLoeKf/3Lj
5odZmMkzOh905s7g7S/Ut6FenVusQryCWwsP4Et/aTg351WrdPTq8BCWV2ewsiPl1QnNq3NVN229umhYyfSwRFh17eRCV1ddJ7VbHSxUYA2VKKcyRaqvCK/g
7Q683SvD0JViUZE72yfZGBhYC8fOAduBc9LwrB+lOKtUUSboGBdlVF9B2QC8OlPmUtIrT30FoEDdqyKsriCvaJd9w9DmLiBWRji98sGqjbBa9Olg1auEV+nX
VzeOjjR67xVnOBCwnKTsLpTCxEBhFPQgJLNixMCQc2eKWjeMjQ34Yy3ZeWB5CQnW3BzUq7M5ZT4bvRoeFodQr0B5hfLAsq1XmpUHvmVjtRVPr+SwCkarmS1W
3jsgkHNv4X2YKzVdUVazqa+gbbHI3XtVCzkbKOsFxsOLjYRCnPg+k1QUZHcN47srIb1yeHWC6iurMwzolY1vAVIH0hVeQHrluOw3wX/MxoanexU1Dspi1QjE
SpZTyWDF7WDhew1be7CURjb1lXp0jO7SWFTde6/s7pVjW0hzKpJaSWoVD7XoiPnOnVm+RRP67KSDBeurkzOkV+UifOVXT5gCK2G9opmlFEtV+BFo8AO9Ojux
9eoc6dUGbbNPFlaB/EoEK+6dRXRn4qJCGRcp11fHA3WNOtqCOoxO0L2SnTeLEQPla2FRfyS0XnUDOlgb1F4R8GqGExdLsD0LeaUqJ9noVelIreKuMKqvqK4w
YtWGp3t1MbBqJYiVLVjz7nPakXGxRniVfn01GKj8aYsku1eiGBgjAjYk8sFwMbDLm5MmrNpwJi6QXpGJi2IZGYKKko1eFYsqLK/OKDvwxC6vGphYqWHVmmis
3LSiDEENd7CwcXHKGoLp1VeEV2qRP23B6V7J9u8l/aVI3HLFQfl5zrBzZ4xeabZelbFeYV6dpZkHMu2rAeIVKOtceqURvTJ89EreCzSSxaqRJVb2xIXOn7io
KkoK9z3wdq9uDAa6ZVtUGTuw5tl7FTljD8woQse/MIgF+kzCPj74g6mvlmy9KmO9QobgwtmccuahVQp6NRwMhgsuOxArlg71CvLKINOBMaoriewvLlbNdLAS
TFyQPcPYEARvmqE7WBHqK4CVZQe6Tg5ssnK1tRXXDzQSzS/8GcXv48vNnXn29ZBM0N4qcoINwSV7q4hC8SpFvTopDqwpJvjtq2xX2Cqv2jLn3EbEqpkeVmYy
WPFOEaw7I+2LDcyr1Our4QAfcYbswFqt4t4rLLP3SqYK9o+C6elViPyC2xVpW7RqWBMXJx5D8FZ5rpyFXp0Mjm8ROxDKlXZi11crDaJXVB4oxykzSnYxoVix
BRbXEKw2VGWYRX2lDNRVvh0o1Cu5/r0ZVq0icItCStYTDNfHp/XK2YtPJpmWdGIILqlKOQu9AlhVyRQTnraweUX0CvMqNaxi5O1OPRzdvw3oYIn3DFeo+2Ct
qeowi/qKtQNrbjuwkMsfKnrAWd9xvUAxSqvMI6A3IqqwIndFiF7pymE+V3Dp1TwzIehMMp2lqFeDQdmyA3XLDkTM0lZg/4pg1fZi1YmbWchUV+PHCp3KBLHi
GILObUVUNc36ymKYYwdypwPzfbi+PbNfALoWy2NKPgYmold+HtOqOijkCt9G/wX5DfjzabZelZfIhCDkFXiFZ6FXjh1o65UzxbSxgbG6e3mxagdhNUOw8hiC
1ISgxauU66tBSa9zpwNr6PfPzfSddZhoxh6M0mr8GGiEjYHUOqR+9ZncBtSrJVuvyIQg5tXC3Ek2enW25LUDAbeWUPsqtxMbq6i5xepkYcWfEMS8WmT0Kvn6
Cq+3Sw6vOHYgzNeHpUJ+7z78gZXEnYvEfAteL5/nM/nuE3HVVwoCaS9fKA0t42LJ6QyjIy6I0b5wcnKWfl94SPEKTwda9dX5OXHZXVh1ryJWvAlBpFfYaAe8
aiV+3wNPfQV5tcg9i6nBTge2gM6+jjQfHcWvQDGPt/ixMCjHiFYRa4WS2rLmbjeQXq3YenWC+sILc7OogeXwKkW9gryi21cntl6B8uq80dwg2/ATx6o5UVhx
92BhrEQTgtRE+2LV5lWa/avTUsm6Q4+rfSU+24ITBYOmLUgHP9UYKNXFD+kxYecCn3CxwU4yVdHEBWlgpalXzg1QB6h9deZMs9NTt9hlN5n2VSQ/UCIXnFis
GKdd0MBCvEq7fwV5RbWvdO/tukNPByaRV/jFwPBZe8ScnXi3Ar3S6AbWyckwfb06GcwiXqFp9iU8zY65dY6IZdjEyjRfD6VXzXSxomnVmBc0sNRK+v0rm1fu
swPpafbw5yVIO0y+EVCqFk4wCvL3odp6BYk1b+vVgqNXZ7fm5obp11flQcniFdQrzVtfod/v6mHV5epVc553hiDklZ5+/+q0ZN/yIEivpM9L8LqB/rNLsvHP
T7PCzZ3JzUmTiXaBXp2h+grr1VLZ3imSgl5ZxCqXFHqa3a1XTUqvYmBlhKmE42HVTByrYL2KtAMrfP9KPRbsvqKPZg8+7TtyDGyJY+AqjZo4CopjYDiPqeun
V0iw1gGz5umdIs4OrLJjtKenV0rJPjRGt8ctTlD7iqqvxFilqFeTghXjXNCN4bo9cLHq7MBKsb5SlVOf3VfCO4kk6jF5MVpNVq/CeUzuewG2Kb0612y9ss68
RXp1Yg9cpFhfKaWhrVcOrwCzbF4hYmWMVWOSsLIOfEQ/tcaceWvxqs7oVVr9K8Xhlc/uKzsoRNt9ED4ChvItfLP2uDPtjF4hXlF6ZQ8I0kedpcar42ObVzJ6
dRWxYvRKZ27fbfPqVFHT718RXsExpqDdwhHdwNhq9TZ6uDELWRFHnZN269WSrVdlVF/ZO4ZL6ddXhFfodgu6R6/sU6QnDKtGwliJJwTdekUNXOAz2rk7htPp
Xzm8WmTvgIp3NarDoVYxg8+ji5azB1RX3BjYCJNXeD2mCDl7t93UNW2oImYxOxudHcPD2VL6/StFgbxasHYLl207cAnwan2jDLDSzbYYq04iWMkqViMUVkYo
P9CnvmpVIFauHVjMjmEQA9PvX9F6xeGVUpqdLVY7adRXfnlFhBjYjJNfBOzAqs7OlhSl6dEr54SLM/ueImnWV4qjV0vOeOAJ4lVjYw5ipadSX10YrDodjBV/
x3DRe9PGtPpXilKtU/cSKbt4ZY9bBJ1HFyFnD4iAq6F7jWnl7FZ9xdUrfDSnNjvIwA9UrPHAJd0eDzwhepVufRUJq9XYWJmx6iuPXqFBJodXSZ8fyNZXFq9c
9xJpRDzdIlzO3gjI2eurdbzerrNx0I2YXx+fe057+PoK6dWKrVcnuL5CA4JZ6RUaD5ydw3p1YusV2n21Yd/1IDusVtPAKlJ95dox7L7LMHXChfseWOmcH8jo
FXecXep0C//8QnS+j3x+EVGvEpm36DKTt87ORlqvzmi9SvQ+qPSpnEivFrx6BdvCMXYLjwWrdGZjuoJ7irB6NciivqrWAvWqE2PewjCNGB6TOAbG8phCTHRa
c0x47BbyytEr3TmifVAcu17Rc0xRsYrjBwKMxo4Vo1dNgV4NBmOsryibPfBs9qQdJhqvtyFeAClfT9A/CobYMxxYX4n0qphpfaV79Yqqr0KdxcTFqhUZq9Vg
rPw5ZSRXX4n0yuJVovWVS69ev0Z6Bf1A1mdvcOZuk5s5Cx0D6xOnV/QJgkvzxez0yuUHlsusXoXDqp0KVm9Hx8pIQ6/ms9IrZz5Qrfr1r+T0KmmPyRUDEask
JmOEOCWgV6bIDyT9K5tXqdZXC/Rpt2WRH7iVsR/IYhVDr9L2A4nPPjjKYD5QtfWK17/K2g9kI+DbTgT04BWiKxLHD9xy+YFs/8qZtygejkuv7P5V1n6gC6vV
pLCKOhvj0StB/0o7OkrfD1TVG45e1V28CuEHpugxMZ3GcfuBQr069NxRJPH7C5+c6J55i7I1bzEZfuDb/g57+lhJ6BXiVS91vVqsB+pVJ/H9VxfPDzRwfSWY
txgeHKR/3i3c88Wtr5Ymww9cnTA/UKRXh4dZ1Fc3Auur0PPsZrY9/CzqK/68BcWrQhZ6tWTxyre+muR5iyz9QFav3LxKW6/q9Dy76/hAozQ7O1usZ1pfubP2
t7HP/vZ45i1QfVUvgv+GWb/5wGEhE71aoufZ3fXVLMIqVH1lJjlv4WBVD8wG05qN6XQQViXOPHtGekUUy+EVR6+M1lDTq2/Hnre46PPsZr2qa2rTp75SnDww
Sb1iPwiESVRfQdsCYlVvpz7PHgKr1XhYRZhnB8nF2wCrYcunvlIgr8Kolbxe9Si90uuSfmBKM9LN4BlpmfmYoDOKY8yzm1Z9JdYrpVBIzWd3zo0pS9VXFwer
ZoL7hbek6yuAVTg3MIofqDm84tdX4v3CXen7KU30HtSO9H5hP70qFNLXq2FZ89RXth9o36WHPt8iydMDI80HNlLzA6PXV4hXafuBFK849VUS+4XNsGc8Bp5v
EXpPT4gZadcZPxLnWxBeFdPXq6Gqceori1dJ7Be+8Fj5nG8BbyhCeDVIv77STzVyHtNi+POYOmmf8SNzLnE4hynqeUwWszTueUxLA4pXlmKloFdDz3lM9t2F
uXqV7XlM8ljJ7Rdu+91RROI8Jp17HtPaoDBIpb5iKiyHV4HnW2R1xk9jws74YW7YyPDKOY+p6OJVKj474ZV1fqDr3JjmOM5jCsYq3fPZGW7Jnce0dsToVS+d
+qo+1FdDnHcbsb6KdDr7qjsKho2BCeXszPns89zzmG4V87Pp69XZcL565jrvlgxJe++CGnXeIkoHa3KwYg7mnOeex9Q4eqmkX1/VT7VV+3z2Rea8W/Z+IjHu
sB7yvNtG+ufdmmHOUHX0yn3erXM+ez5fSl+vzspDi1dwp8gZe440Eixy3+7IszGtTM8mHsd5t9VGPq+kWl8hhtWHqtz57Fuh7ieS5D2VVsk1tvuJ4IELpFfW
1m72fPYFD68S0Sv3B89UFZ7PvsDTq2aT0qut2Pd+uahYMfVVmX8+O+BVuOoqyrmcP6uqjUXnfiKcjY3mOO4nwo2EQacTp3SPCvq+3SvsfeXI9ivIq9n0ffaz
skrfT8R1XzmbWO0rjBWjV+x95cj2K0qvEjyX0+NetACvatz7NXL6wluX+X6NPn5gG/78G037/leIWdb9GqGCLOfz5Uz0atl9v0a7vnL0auKxaqZwv0a2vsK+
Bf9+jYBXevp+YItswBLdX3hVHyqKRoyLiB6T2Rp7DIzqByK50ueUoVZDerXE3rfb0ivVzauzVHyLE4Vzf2FrkKnRrGsQK+K0R8VKUA1fDKw6bV1RhnqNf39h
zKsh4lWKfiBiWMvZMIz0yr0BqzSrKGqDnRBMcFdP7LsApnqPdZJcNFRlbraE9GrJ1ivEqyWsV0tlr15hbiSrV86GYaRXZVuvbiK9QljVo+yWM8Pd/WXMWHV8
sKqrijJb4vDK0qs64JWWfn21/VqxeQU7w5yBC6czHMMR9EVJjBN9n7Ko91gPEQE5OXuHrq9w+6pM2ex4jKm072FQCnmgdXAMGmTSaV4tndvORdvuDEepr5LB
ajUyVq3YWNmuBd2+wnqFx5hKL15sp1pf4XxQUU7XqAFBwcCF8MTbmH5gzBjYDPbXI3lMdAeIdBo3kF5ptl7N4/rqYAHq1WB//1b6egUPkq5SejVv80qjbPZO
0OnEMbBqJoNVM0WsnNOYNP7tREAM3E5Jr+iJdlVR6Rs2Oj/MfMNFLJFaxfWY/GNgwz/+BeHVkomBAScmoL4OctnPy5RewWkLMm4xyBWy0KsTUAWTQSZr4IKA
hfUK78QnWG1x+/cpYhXos2eBFTVuQbWF0bQFGbco7RdCTrNHqa96gFf8BlaZr1eyLlOkrL0ZLV8X5BRRz2ZnOviWXhkGfEWVbb3SUH0FpeNs4VYhN0her7wf
PTlWlvG9gXDz7MQ5lY6rVyGwal9QrLZkTrtl2leF3HFItYpyLue2phw3qtwGFntCezdGV8SUyQLj1cLCCGhEv/cVpVcGo1dl6rRbxKtcGrzy6lW5VLIbw6SB
ReuVdX/hUFi1LxdWlF5xT7utNnK50nYq53Ky/Fo9LlkNrEWZHViyHhOviy+RYzQTytf5HXzf8xLEE2c4foMfrebo1RKqrxCvls5z2ejVWal0vnS2YJ3QXnVe
OTcxr6x9jd04p2ddbKw4u6/o025riFcZ+IFvl0p6jbsDK7mJdlPQwcoiBoY6j67jmWbvWKdyoq4wY1vg3cLQtlBzuZMs9Gp+MNDITnydGIIWVo5gxcaK38Ga
OKzc3oVbrhjbwtktDLA6TdsPRAwDvKJPuNBcE4KOXvk7gnJRsCWDWTNE/AuIgO7+vdx5dO4OPi6vGo4dCLCqVmF9BR2Es+ogl7uVhV7dQryCw7461CuqKTLP
7mu8kFiZcnuvZKYDW57dVzXLDgRYheZIhHPOtreVgVKndmDRE+0hJgQT8NnD18I0Yi3pCCi9/xQhZdOKmmICgmXtvoI2e3a8UgbHS6CeA98W6ZVm6xXaKeLW
K9n6KhOsmv5YGTGw4k6zU+UVs/sKYBW2uopUXwFe2cYFzxCUnRBMKgZKINZk83VpvQrvBxKLycoDqUnOWhXwSkdb4hdu5XN5DgkOrl2bicqrmWvXDjgfPh4c
34K8KpZRfbVQZgxBw5CcELzMWPGmA1EeSOzAl7mXvVTrK6vCGg4GDWoHFn0rVEuwNFUlYKUeA5uR1CoZveJPnKmKBn92+IPddPSqSk/d7u0VOSSYvXatH5VX
/WvXZjkfPhkMljGvdCRYjl7dRJoAfs4IWJmp65U0VkZ8rEh9WGOmbqu2Hbi3N9hO3w8E68bgqEGMi0XehKAyezCrqMKuiO++HmmfyY2azbGmIPYFxD85fylo
lh3FwCH4D1AUg562IHq1hOzAhaVzwKtlPjkOotHqQEDJ+cHgHBdYSK+o104N1VfjxaoxEVjNKq7yah7rFbYDW4BXqdZXtid44+hIoyYEKV7hAmuoNfn3wArX
FTbNECjJ5xbi+Cfoh8hHQMdiamhai7Ut5rFeYTtwsPfsRFAk9YdRaDXsC0qzYbE4xLwihiBtXID/Eyms4ijW5GDV5WPVbgKsvHagPR042Ns7DecFRtWr3tGR
Pcnk2jLc9DaG/SbapfCSRYxEQc9DIgYK+yGy+3l4HRGoV/RkDJpmh3bgQnXw7NkyT6/OAD3uRyDW8D4g5BnvX5aPjpQq/J4HSzpbYM2j/xs8dxsNq/ZYsAqv
VxJYiQ+3qAOstrPRq+3jo9JqxZm40MtR7oEV3BXxj4EtD0bSEVAcA+NWV/Y2OQPJFWVbLEDXQi9DO3Chmn9W5BOkeA0QJHQqeADoeE3wFQeHgyousNDExYKn
M2wkg1UrGawa2WNFXAsKKx25gSq2A/PPBtsZ6dWNw0O8Fb+M74FV5k9cdLqh92CFjYJu1HyWP0LeCjjAXwo+LwG8htjyCuiVgsurZ8+KXL1CdRJg1sx+iDUD
WcWvy5aXl4eHhXN8NzvYwXIVWJzzs9JTLIJVSw4r//wvaayY8oqetlhsPHsWobyKsE8ErMrh4Sn/no1xOljhsnYeowJziwB2tcxwmaD4vASiV3RXGOoVmg7U
lpSnM4pIe4qIJWFXX6BWt5aHhcJwaYEUWMwkE+oMT7ESTltg20J9+nQYYp9wLL3aPjxEnWHVW2BJdLBS0KtWjPgncmxD4mTFeQerJp1aaMi20FF5tXT0dGZZ
oFegxtoPzaz+/pmAVWAVCgri1QHiVY0usBoTi5UPWmH1SgortitMl1dHT5/2sqqvtgeFQb3CO0PQtWcYZRc/+3YaFRavFvbGwXDZICcGBswGOoi1TPdcjKu8
gm5gGdsWRzP7y7eWxfXS1wdh8sCDr31Kr+VlgFV1QbM7WEyBBd22TLBqhseqlTRWXR+sXOVVzSmvjmZebGdVX/VeFwr0FixXgUXHwM4g1y/5RsHArN3GzPCT
nCb7aDrvByzDEETAtk9HxOsvlfr7g47dwEd6xZRXNegHovJKP5+ZOTyHUuLHLfeZMs49487kPmkZsep8WSkUlpcWyMTFzRpTYKWElSGPVZPFLQirVkpYecqr
RasrPDNz1Eu/viKa9d1CwS6wXB0ses9wu5S72+/3c9F9JinNSqAWjp8J5sEvejdfotJApryqWdMWIA1UZmYUcR5Iswk/vMv+tyBuQePCLrCgXt2ssQXWlcGq
44cV72wLUl7NzKhhtSq6XvUKL0/r3A4WdTgnBqp/N1faClcRR9IrjmalGANdni2MgXn82+ZLlsNEp4Fa7WbVKq+qhzMz56H0imGZ7CcsI1adL58DXuEOFkwD
azV6RNDOA5PFyphUrLoirOi9wmx5NTPTy06vto9eHq0JOliYWKX9b8MfvZ8bdLe2xh4DgzGTjoFi/7Yz2Ee/8rfzpRvItaDTwJu6PXRbO5zJLUvoFc0lnlZJ
6tXyUf6whvfiQ2LddHWwJhOrpi9SofWq448VI1dkrzA6mr2ydjizH3qWPYZeHeWPcIHl2TOMHcEhAaoVOHcm4zNRUTAwDoZahlVdeTEK6y8hi6kFKhS4NG95
BacDFQV1r2ZmCufn57fRiz6UZoVYWK2AXp3fPswf4Q6Woi+BkpxOBJFeJY2VOQFYtcNh5R4OtMqrxcbMJ0eZ6RVQLD2fH/L3DJfxRNde/9nR223OST/+c2fR
s0CxbyGlVQbPXZL1l+h5s7ePcv0cLq+Y/TxQr4o2r5bP5RQrLrsgs4b5vOoUWEsUr8pIr8aKVTNkLhgRq44vVszJ7GTvVRHvwf9k5iiCWkXWq14+Lyqw8MjF
oOpq43vwChsDzdRioBlPrzzzZtUB6l5RcrWAeYXKq1phZuZ2lnp1DmOgVWBVmQILOoIcrNiJi25Ibk0CVu1QWDFuYKXu7GmsHz7Y6WVZX20fvjik74LldQRl
ZgTl8wo5lCLVwqLaKmQMpPr36N7qrj0ikFYKLq9yM7nz8yz0ymJWIV9wCiy9xjqCU6xcMZC4gai8Ws3t5ML3ruLolf5i39qD5TqlvdwSzwhK90XEeXtCkdAQ
9q14GElEQO98NJNaQL3C5dUKSANv3759Dq5lslJi1PIy/j5qfn8FJoJqcUm/yRRYZWv/QQpYJVVlGRljxdxJZGfnMCO9Ipql7+8PrVEm3ky7h1hxvFt59zYi
ZqYZ3Lv36YewZ317GiKQVxV7iKmws3MO9cpy2lPLA3F1BZa6v69W0SgT1qsF3/EYv11YnbFlgdlhhfdekTRwZyeCVsXRq97hfgHvFSnzHUHv3FkYbl28GNgV
H0oMhy1uErnSa4Wd3O1s9ep2Yb/wFvzeRVUHQZhJBC8OVqY8Vp0YWFGz7NW1w49zvWz1avs0l0NOu+UIaoIg6M3ao8TA4N5IDMzM0DHQ6zB5oKqxclWxeHW+
c7+Qul4tU74FFKxcDjntyBGs0Efq87DaSgCr1qRi1eVg1ap53EDist+/f5i1XgFeqQJHcJ6Bqiva2RMla7fiYAyO+WsVDyOJCOjN2NnZQGhcHMBjzmqF+/dv
02sZPpYTViv0VZ0FeKXW4J16DhCt6ERQiFX3amJVp4ctAFa9LPUKKVYh93KtwnUEyw1OdpGMYiWoWb75eki1ss4NtB0m12F0NSRXOnLZ7++B3Mzx2dPNA+H3
AY9CjjiCqo4ywbI8Vp3JwcpMCiuXXHm3iCC5qqwV7ue2tzPlFRwRzP2m7QhyW1gIK10X7uyJHQOj4eafr0eMgei30XTueLSG5QrxSl+5f7/g0qvbyeoVqauY
BbCCjqCuFlEHS3BywkXDqp0CVhSvUBrYy7q+2j79zT2VOvaWPkZwvkmy9mFpFp5NF9AXkYyBCddYCcZA3DttK0VlSDILdoapgmZusVx99JFi6dV5SnrlCKGl
VyrACgoWTAT1ineWaYoVMxtopYH37qnbkaqrOHrVe7mXtzdhsY4gOfe2PAuQcrVFQvVFfOIgiYSSsdB6lvVJ8giJz/XhZezqbFHlnEkM9KoC5Epf0N8CWN3m
LDJ3sZzAlMXtZe+XX8/v5Vd07AjCfiOdCEbAqjN+rMx0sKK3Xq0CrHoZ11dQs17uPUOnx1iOIC2nuHOuufxbEUod6cyC6o7EqoVbPnmgGYCXOGMHP7LW4jSv
qlW7KXzvHkkDz9F1nrxvgXWKfH183b6df/ZshTiC4BXDOBchsWpPGFZmwlg5J1s0AFYR1SqWXp0+e8Y4gszwrVRfRCoG+mBGxUAxdoYrBpriCBgcA30ydqsU
dvXvoRtYBbJO0sB795Tb6wK9iue5k6+wzJPDdRVgRRxBSCvPzMVlxKobHqs6db8DlAaOQ6+2889erJLNIigT1DxB0LQa+f59kZB6Fa+fbwgnOKPoFd0PsX1b
t1xVKpZrUbh39/YKeJwzj0RrLFuvnAf4jvln+TreLAL0quqLlf9Ue1isWpOD1VYgVnjWguzAB1j1xqFXvdOnT9U63xH09PHlsvYQebvNMTt7Z+Kh4cnTSfQz
RF+s3faPgF3hXh7vXEzZ1byqVg5UOEJ0DlKL9fV1vmLF8jCsPjC3ugJLBVjVgF7B7XouR9AXq+6YsDJ8kIqAVVcKqzrWqwI6P7p1726hl71eQcV6+nTfPpaJ
PUfQ6uPL9rDC5e2MahnhcvWWH2LtwAjI3XflPxoIs0BUXYE08O5di1N0/bOcnGIhZp27vj74nusAqxqeZcLEKl9+rLphsaLODQRp4N2722PhVa/34umM7Vy4
BYs3H+PfF/GJgW1x6GL9JutqUe/TamX6oMSPgMExsNuljvbhVFcgD6wiN/Dmyt27UK74ehVHsfzUCuvV+v7MzAoc/gWChRzBBQmstpLHymCxEmtVFKw68bCq
M82ru3HkKlZ91VNnPnlNnyNY8wgWW2ElFwMZr0kuDlrPNEPGwE6AXgVVV4BWuoJdi/zdu8rK+kp6FRbhlqe6Wl9ZV2ZmXiPnAglWlSNYE4KVIdG7j5pbBFVX
aOcVdi1e3v3wdeTqKqZe9fYf7NvDt7WoFZZMHPTHDWNn5/CuR8BqC+JfQL4uztjpEGifmQX7sStP786s48VTLGf+4tbtUGziqxSjVkiw9olgTQBWRqZYbUlj
tWifG/j0w6e93pjywJ764AEWrAI+l0lUYanCfVgycbAtgREnr/D2F40AzNqB8U+UsSvoZ8RQuasr6FqgkdvjDz/MY1ZR65zKA29Fddut+fXbQt9ifV158ECB
zoV+oFb8quF4WJlyWLWEWLXGhhU9a1FTPvywMD5e9R48yOHhW3Iuk7fCAv8/w1nFry+STAz06pYZHP/8YmBHTq8QVk2lODQ509EwBNawXC3o9ZcffrhuLz+J
Wb6dmFo5erU+8yBXh7IJ2yLVIKy62WFlxseqnSRWaOfVy36/NzZebfdyD3awc4GGBBc5QbCllWa1dvAdK6LqlX8cNEg9JZdjhI+BdpdRm1U0UcYO5UpfqK30
+0CuzsEr3Kqx6Cpr2Zq8CD99gT+HfAWmrkKP2+h7nq8DrFYqcPj2oAJFNDxW3fhYGT75BcLKGCdWjlw1+v2X22PUK3XnY8e5gDMX3qxdVXn7sHzOZ+oIoqAc
x0ItmfjnRojN2J1KWPVMm1EnEgNi1fP9/jqlV/jhp1nLMlolVCvyHZyl7Hys1CtQsMJhxXEF5TTrwmFlVVeVtXxMuYrLq17u4xw9JMgEQc3TF4nUGSEYpZUH
+maCHb85C7YONj3TZmUcAisHMA2sniO58mSBbK/J1q7lEFp12z0PeE7VbRSzAFYr1QVitQdg1QnGqtOJy6dQnoW/VrX9sepKYlUtYJMdyNV4eaXu7BDBKnsq
rDKfVxJ65RcD2xlEQOkYSGPFN5jgkVl6BctV3qtX0RVLNAso1CsgWDsKrrDUMFjF0KsLiBUy2fNj51Uvt0Ofc8FWWPbeHsbBDYiBnUyyirD5BVevrF3CTpex
wZGrIpSrCqiu+o31Bqhz4GPltrfCYvtZUq7g8i1Ov4qtrlbId4Q1Vu5BbqWiLxDBcmPV4mHVnSiszKhYdeWwwqfcVoFc9bfHzCvbageC5c7a7bthcTr5XKdJ
Ig4mEAvbvtHPP/556g62z1gTZOweuVqXcwbx+Re3PI9luZ6Va72Wwqo9SViZ2WOVhFzF51Vv/5N9+mAmThA0nCDImz2TjYPt5ONgO3r84w2b8abNYMau67C6
ep9lkysP9NZHy1ZPy3cHo7iu8uSBQLA+2V+p6vZ9y1LGqj3JWDUFWGG5er83dl6pn8zgbVicHpZzegKnlT+mGBhGrfxjoJdXepnbD9FBCPzgA4Fc+dZYtGYt
37a89OWgTxB8p3V4l7S6fsGwavti1U4YKyhXH7yfHz+vevszRLA4Paz5Bl0Pr3Z4s2chY2D2tTA/BmKkVil/ib4rBd0PgXL1/vszzsv7fN3uY62La6xzexaX
2aPPzFaIPnMFf21SV52vU8NM51Vdl8SqexGw6iSDVdXqXVUb77//SW8CeDWccQQLTZ5RJ8iUdacaXlWUgNmzMHGQwk4Ov3agUnHin083BFfCc8pqm9e9t/by
WCHw/ffzG8b6BnpEUKwQa52rVuD7gmWoiWHVkeqQcHjWDsTJlEDKfx46NlaTwKvei6cvqKGLGnP2LTmtHZ73U1TEXSz5OJhInRUyE+TNxVj+EpyKMTy3VLdO
SkAhUIchML8hSs5Efazb7lkM6nHuep57v5VwvXiab6AKK0Os2plhJfDZg7CiJwMRVr2J4NXpU3LQhVL0nnQxT246rzgTMt2k9EoqDrYltSqYUa5uCEnYtaJi
eE75ZvbywBB4LW9sGFAy1jfCe4Lh9Iq7kFqBhyqFVTEYq050rPyZFhmrbkJY/dq1CeFVL/8sjwQLj7Wzdxcpa+hE1ZbaCuhihY2BMX0LUzq/4OkVvtcaroPB
r+b2l6yTEnAIXGxcu5Zf3xCLyG3OzIW31nIu/kNCrwCr42PVnVysuHoVHqvehPDq9NmeumYFwZorCPr6TMGaJRcJaRydK9TyVypPvk77S5x2CDNt9gJghTer
bKAlcAUlZjD8ZysEtRVRK7zUCcUqBF6dcFhthcZqUnjVy+/toTOl8UkX7FmC9tSFYbcc7TPqYsRBV2YR37MQZOv8fN07E0Mn7NZ5WQoZjsa0IpxKPQ/08y0A
u8aElSmrXePHqjcxvDrd2xusVqmTLphyWHdj5dcZicavmKsTLgbysNK83XsyFUPJlY9eYc1aj6JYfkpFccoSrHBYdXyx6lxGrCaHV72X1l170KY5Vyff2t3j
QSsoBoZSLJ53wXgWMjGwIxEDXUh5dvKU54m/RArh0rVrL4wgvVrPwLcg3MpfDay2OFi1JLBKhFZJ8aqXyxWI186Zay+3vGm7f96eoWZJxj/eKQlOwk7v5ClX
8D3/LN8WhEDqqCF/xQrJNH+d4qkVXFcJq64MVos0Vr2J4lXJCoKKNdfORAXsM5ETf1Rmf49MHOyk7lt05LTK7jG2yzRSTY0zaUFC4AsiV5BTvr7FelTnIsi1
sH0Lwq5BSKy6WWBlpoFVF2OlhsAqP1m86hVyOVIOK97GSFmjoqAyq3c8u4dlYmAacVAGI975S1pRobBiSn+mHQIL4R1aLEgXa319I1Cv1iN6FMIM0FppY9VJ
Dau2FFYutQrCapHC6kFvwnh1msuV1vCYIMdnstN201RKq2F6+WOphcUx0M4rVksKQYq5l7DtL5HMgjYtkF4EZYG3w1ZbRKduB3GL4pXqxqomwmp2Vbx7+HJi
NWm86h3u7w+t7GLR4zNZ+1Ebpbk2k7cPDn3jIF+3sot+VPw7HLAJ+1ypYXj2nVq3UKILYcO9NqglUWc5ueG6hPtHV1XWcv8AhQyx6kwEVrOSWPUmjle9/f1D
3Mm3Tr9lsgurM6KYTEVc6vcLgTMymeaBovhX6PdLzq5TmFgoZDJ6npewF3H3focxLWxWBeeBgZngulQWyM0DDSNhrDpjygNFE0yRsepNIK/0fN7KLghW9LC0
NS3N7B7uHvf7/QH3xAsRvxLJNYS5hE8MHIAfVWGwIiciM6G+jnfy4HtSVJgsUKBXct5gsDfBY5NIr4xhAFbNC4BVNwWsJpFXvcN8vsH4TGzarjU9aCkYKhm9
SiV3F0ZATtcKg+VBijklwe0vNURZ4PqGaM/IuuxZaEEcs78Hj1fGFCseVr2J5BUQrCOSXVi7e5hfpMZ2HNsd5W6/f8T2RrZ4YYiHW+jcsCPEJjj+4XXU799V
3B1hvcybNStifwmEwGP2PC/HFTTka6zQy9Yp/KDv/kXOFDt1Y1VLFat2+Dx+DFgpk8mrnpLPK3XGZ2LSdnt/D4mCKoDqsCuePxNn7p1UYl+Ax97tHgKwVPoE
Ope9NE/8JRVnFnV+FphNHrjulwaCFQardgBWoiqrkzVWVN8qCla9CeVVb1AoDJ3swr0flezvsXilfhvUwd5uvqTXFCoO2s8TLCFGrl4IqIe/bTUZvb17a98p
njVD/tKO4H6FG4xirSerWBusXhkuvSLrSB6rNgcrH73yRyodrLqeCfbQWD3oTSyv9EJhgLMLRalitBjtJUcoILQQVOLeiBihmJrlh5tQr7qkc4/AsvP1JmMv
lfUaPWtWI16g6a9Y68lngW7fwuAuzYNVfeKwakfHqh0Gq2S9wOR51XtdKChoWNo+8YdN250oONyBUHnnz0T9EX/donF0Lt/VFTqAnnlAaiwagLVzavfu5911
sHNmKpo1y/vfs9DDLyn/XahS67ZP4WUTZ0OGkgBW3cSwaieNVScsVpPMK5gJnqLsQrX2o7rAItNnxky/n28zZ4FvhcwBXfGwE+RXBOUW4kzQAgqufL+/x5s0
s+0lOmH3uW/1RnqaJZcHmmYorMwssGrLY9VJGqveRPMKEgsbuPbZj2w9rBGshjN5wcR0PL2SXiFioLPbAOTr+ZkhZ9IM20s162xHZNteC7rHLq1Y6+wjJI/o
h6xeIWJNsSJY9SacV9VCoUTSdqsz4gKLREGV6o0QvML0GwU1sRMP3R8NxE3k3TJIAWKoLU4EnCcR0E7YeVmgS6+c+faN1NWKe18pLWGsutGxao8bq0nnVU89
PFTttJ2zv8eOgsxZ4LwaSxAJba6Fj4fdgNjHzdddWPHmoqG9RHdD8Ain8PwhseseMjfccM0BUowSqhX9UyWHVXeSsWoFY9WbeF71SodFzUnbEVousBotz0yT
zy6fFPIKyfyC2sLj6ty7IiCVsFe8Frspwyo7/4viXWy45isk80DTnGKVvMWeFq9uFIulBlUPe3r57v6wXRB7OllbEjGwmxA2wrN82MyixVMrq3dfphJ2n33n
LmaJFWsjglZxOGUI97rrFFbllLDqRtWrIKy2OFgxvDLEWFUZrHoXgVc9FYLlpO0oCrI7UhtUb8SelOk4p9VtZRsD/bN19zQMjIAN72C0fT8K3LnKm3J6RZ17
Ec23kHEtxDdDRFjVLhBWnTSwuhi8gsRSHbAW3ZOCNYBVi4MVJ3P3r7M4+iV4dP01it8H2bLm3TwREGBV86oV6d3jOtj/rC/PvKDvcjNn3e/JXl/d9xyWhLHq
BmPVTQ0rOrMwQmDVuyC8QsRC2xBIFGTSi2oDrZYoCnZla+Hk83TXPCCz04CJgGBVPREQ20usZ8E939pvXlDauxDngUZgbUXng1lh1Z1YrHoXhlc9BYBVr9pD
MvS8dKUhhZVM7i4XByXin1itvN5Sq0l+gYorAhKoYJNxJ/B8Suf+4gFVlvQyrMthk0HdN0B8LkvJg1X9AmDVTQqrB70LxKtesTjARhM+pc459aeytra6in9Z
vMdHUBNL+xYpeLdsts5FanV1da3CRsCibS9dY7wBnmaFUCx3veWupILUygg8p29SseoGYLXFzG5Gxap3oXhVHwwGDRusRTtvr9RtqOwo6HRH2h1B5r4lGQkj
LI5SebN1bwQEWEGwnAhIoIL20vFm23q00cXTLQ7HNlxz7tJKRTrAGzwHkPfN8c9lPXQ/rCxehcZq62JgpVwsXkFiKbgeVguKnbdX6mD5RkFP5r4VybPoiPIM
Ccy6jGErRAr8JhUnAuJmCLaXfM55tTWMs9MxieWarwAPz/f25oS6C6vFbLHqpo5VXYxV74LxqjccDFQLrLJVY9VDYpVyDNwS5eru+Gdh1bCwQrSqW517a4AT
7TrNb7Zl9ErQz9oIyzG3VrGpH/+bs3q12VZZrBYvF1arPlj1LhyveqcArNVFSrHwZCeLFkkwyPmqHLyCEOpIx0Ep3Lo+2TqVrtcZpEAEVP0ddo5mEV8huMaK
qlacuSWh365ysKonjlV34rDqXUBe9RQqCtp5uwArOgpa/RFB7h4zHnLjnqdpHyoCKlQE3Nn0rja6vA/zHfDl3+FNuUvkhobXoUDL+prvmJsm97vin8e1UsHK
Rmq8WK2JsHrQu5C8QsRaW3Tl7eIoyMswbLyyqIVZnNpmuAhYXUUOu0/uJ7IuOM6FXC7IPJ+nVRKL5IRurKpcrBrjxGorYaxSpFW6vOoppZLaoMDi5e18rAI0
K0YcFMdATl5hGsFYWYnFKletRFqF9GrT0iuRYlH7SQw3lzgLfhVKr9ryegUUC2C1OkFYbflh1ZXEas0HqzRplTKvELFwM99TYyET11MTG67MXapHEl+r3Dix
2Tovq/BEwDWiVpshTm/g782X0yxDrFaGvFq1bX3dvAhYdZPDKlVapc0rSKwhFQUX+VGw2RJh5ZO7e+IhGxs9H9vaEn8d5+w7FisLrGYjKAIiqDbll6UbJqyy
qIeBLvshXvZzTPuiHuDrboq1ib8QVtVsser64RUSKyMUVr0LzaueCsDCUdDp5ltRkOo7uqssBq8Ovccmfi3sue8OL/55s3UGqRrbucdq5ZP3iWou4f58oYIZ
viu4tnJ77FRuqEwaVtyqKhGsUqZV+rxCxMKKRW68SWMlzNzp3D0wEnYDH2Kt6grzChmsCFQoX7+2uRlVr1ya5WiXQLNspeI8Ni0nMLRebW5mgtXWJGDVu/C8
Wi2VlOHaoigK0hlGMxivbjdB38JBSRT/WhROHm/JiYAIqmORT9H29QhpvTJF5w1KLFPSCeTqFdaszWoJKpYfVu4qSxarblzfQgKrljxWysXnVa+hKMoQ90ao
80l8eGVNDLD3aObt5o257F6lBFZoxsLuhNB7eHAv5JqyGWu9g6534iz0NeKtG1cEq94l4FVvlQbLPkeBFwXpzN0wOXHQi1hXKg/kz78ExT9uVoEiID4fgYLq
wbFU3tf27w+/4/junnMHncvkna1Eff47beF3CswL69GwMtgZXwFWWxGw6qaAVfq0yoRXoMZSlFMyMa0UyMk/TteRqoidOMjNL6gMI04s7G7R975gUzJDCivH
s63UEVTdze5mAiuGYiXx7eHvEAIrF6/4MTBFrKR4VfNglcUrPhte0cQizRF6+EJQZXlzd5tdHc9592Ld2nK5SVTs67htOT5OVLpu5+sOVDtSBrufXrU3xXpl
svf54WsVo1ftzRh6xRLLxkqQDTZCYbUlj1U3Rax6l4hXPV1R1Ebd8XAXqe6I2L0QYtWNFAvdaLV58c9yluhsnaNWpApGUOXJ19x0Hptx9CukasWrq+yf2V6a
NFaN8WFl8LFaDcSqd6l4BYmlVAlY+CAFceYeoFnttujesry+IztN3WGzdIpRdPwTcMruhKikCq7WSxCqOBxy/PB3oOe+KfLcAx7W50bz110802JjZcbGytlh
zMHKCMaqJsCqd8l4hYlFPFyl4O6OMH1HV34hZpb4lLKu4Pwtzz06TR5WTX+srCp4cQ1u5M4z3yMZzQqhWAlp1Sb9S2hBWK1Fwkrop3czw6p36XiFiKWRrqM9
geauskRx0BB0ZnzORPCeqeC+j4U3UxfjxHRCcLpeQ62QPMWjWHq1uemoTlStasfTK5tnGsKqVnFNC44NKzMhrHqXkFe9iqqqOqmIQX5RZr0mVxQUYOXel9dp
B5yHTyMm5pUor3D6ICQCVqtlkldgc+nasUSLc5N9hNOtTX5F9U5Yn4/5GQKXngZWnTFjpfQuJa96raGqDq2KWOF4Tb54tZj95abEvf1E9wo0uSi54x+3sqoq
BTpdf3Dsw6H4rnva3roP197mYLXIwWpVAqv2ZGCVIa2y5VWvV4VhkCTunEkZN1aMO9iSObmhzdz7JWBDIUJKjNUapwouWnkFp7QK0Kzotdc7nkd0ndqU/on1
sFi1BNlgEFadbLDK9IWeMa8wsez8AjX0XZm7O3dnI6EbMdPvjGTROS3u2AdR8ol/TrZuFcFkHCYfnPdtxtWtNpEtk0iUSXSqnZhWCbmmTyZWvlolxqp3qXnV
MzFYJL+o8ipiNhfkYhWQEUphxaLV8MUKJOsILZXqhEiVVmF1zFuLiS+fRxhdEq9GPKyMcWG16MVK6V1yXiHJsk1c+IvzqixeHGyyQcuNmcQyOBix0Y+LkxUB
q+QnBnkFTNfDcGczhneRwGxSOM+ClSw+VrSDkSJWrYSwyvxFPgZe9SoKmpSperDyyS/cqoWx8r0FjZBVbAbYYqBCfq0Aq4oVAF+EK61C6JavdnVlNGoz2R9L
vxRY9a4Er1AnS9XrdhjkxkEeXl7E7Iyj5bk/jbM1qeWJe96ayo5+/vGPeEvRckBhnhfQ33L3udL3LNgW8QXHSuldEV5hZg3ZMOiJgpJY0TgZzH4KZvHRasjG
PzYAPjjuXp2lBWNVj4iVkQVW46DVuHjV0+DO1AYnc1/k4uVBjB8LJZcbo6D4ZwfARRwA8ym8epPKA1NYpzGxasXEqhkLq/G8vsfFq14PoqV6Mndv7s6LhKIc
IypSMPoxFTA3r7iKYuUwSxarBg+rZqJYrcpjpfSuGq/g+e0DtblW82Tu3CyDyy6AGdYuf9zgv7szdCf2uTMKV/xzAuBaamLlq1/BV/pr6ItV3ataaWDVCI/V
2F7cY+QVvjOC0bBrYtptcvOKHwmloyF8TqPJ+3QxVmxiAQKgkYditdW9emsLMWuCsaq6xQphpfSuJq96w+PeVrtlJxj+muVEQi5mVFQkD9/Fj36i+Fetr7ba
3a0H+e6VXaqy1U0eq0ZKWG1tP8iP85U9Xl7Btd01m6u1YKyoWmu1EX8hpFz1L0bK69dWamsts5vivRcmX6/w493QWK2OB6vtcb+qx8+r3l97t00lGDZePDfX
joVONAyD2yqpp3ixz87+PPGvsgjSivb/394Z6zgOQlH0PzaNJRdpRinyC9NPM+2U07uhROIDRv7nNdhxDAYMBmzA91rRSlusVr6cdx/PiSGkg4baUoJX9PQ1
nQNXg2SybHVwqoR7c+tj2VNougpNX9EKqujGO3ar2kvZ3pNOyVFevee0nl7lsKLz4GpoBuXWfVkHtY6NtfBdDad6qL1mPbS1b3DJXP+GLfCwsaLddXvA9XuC
w72S3Hru8upm8or14MpMluqVt1t6n9aVb+4qWn1XwalyeM94Vw1zDu9Kpyavmm2vHhG8WnKleMUyWc7ZcDU0g923XAfXjt01ji2cuz/WumvdWRG1Zmqsf9+/
lNTZ7wXxltCrx5ZXjdkrls1izoirV2a15g6jbS1O6bXtlaEDbM1ZVU1+Ebd8IsbM2uHVw0RVsFcso6WcFVevzGp1dXCqhI2NLmdNHklJJdU/I1XVzis85xeE
ZOYVy2ohZ8aVyKyv52P19FF4tayFbbBTU+3TdBW3++P5xakarz15lX9meZ9pKQ0FxUWP9Gqx/9V4xTJbxtlxNZDFJ7kfy4ckkmNjLXztkJ1dayWHjLVvfF4/
UkUuNa/YMb8Q3eCGV4vkSuYVYdkt4gy54u3g79BiPHSz3LkS7udK3f0q+9/Hk3+3gqqas4v6nodhPQM5HZfEnkneZ3zQOaWUG3O2VzTHFZwnVz3TFkKpEi5q
YdNuqZn8kWufWv14py6i6s2RUx9YVP8Xa3YxMcY/p3qV5frNlSuBFi+EH/LGWHWrmd1qtpxqNU5JXjVDT/H5/bOOqnVmkQSZRVLnlP/MbzOr5NBy8apx8qpx
9IqyXFdvvlxNoaX0GHrPFlVRubT6t/4HG95TTFGlcrTJUldyZlnPtfTg7ASvWL5rN2euXuNBUQnVDes/F6cMfile3dqx+nXUQz594jaTPue5dk7nyQed7Utd
Mmotk1d2rpp9XuW9bnPnak6ttV0Wwtzq3sKor02ofOcWBk7Oy7GQuTpx5Ywc5BXLfdXmz9WUWt+iy9jnl8Un3lGMScWot2JlVpzcipBTEj9+WSXExtQK9Opm
9YrQElZsGVzx1CI/vBQ+7ya/PCV84sXvlyThyJpX5PCcCpu3+3KWzivGylivpXA1PtYiv6IW8mLY7Hbs1rT3+2AT79IJZZOo+EhXSH5FybDkUvZRu/JJumdv
JfCqFKaK46rv/95+PfkDxJuXY8NmmZ+3+hx7P7Kr93szFNYHxp1VROwLQ/pAmblAr1rJK/ZX1EItjKt5lNENnYZwjP/2TZzNd7PhJJ7z85/QfXKbeOvHFCl5
tZu5FW8026wK50eTV+qNpeFelZRTRXMl2GJ8+PQjzpud3iu8/B7MfXGWzHS49Bc/32xMqYBeL/bsIn5mBcwvYmWVypwYFAq6PL1iJTJVNFcvuhj/3WEnTk1a
H8EznmHBDwXsOk1G2bTaa8XrGY/LMaqyEoUXZtpTbd5Td69YYX1fZVwt8BLrXnprklhZ1IJT6JxiM79oKTOLCLxtzDFkvqxe1bAi6+BKxWy8dotGzitLbr35
oykzKhI3gXmllfCqOlXDlS9LseYURc7bFd4iMkd3M/dyEFxVn1sbGcZisqjPNrdPEjF9NtEYN7Muhi7B1V6WaKL9lkMfSIvqA2P3hHUyVnVezZT1SfKKpsyr
05U8r6oW5hYH5pVjdsmzDLrIIaL8vTGbEueUx3NhzC36KyRXNBn3W6yWbIqYT9fYU2FucfBz4dp7QzCGvEJeIa/AFfKq3rwCV+DNN8e0WSYzyg5hwJJFCTLp
2hmFPvDqfd8ZM3b0geCsvryiW3lFkVXg6pT9FvIqiL9rMXbZvFJYS7bfcuQz4cXS7qGQU+Aqcg9oYaScHEs5Y8fcApmFvEJWgassWNqcTVw5rzC3gE7cbxWt
BTvIKHB1RB/o2O/RaHN35vMsOFF/iD4QXCGzkFXg6iiSkFfIKnCF7EJGgStwpP2+E0s2V08+Xwdn4CoWaz2yCgJXuWZW8XkFzsAV9l07mQE34Ap9IGYW4Aq8
ZckOsgpcgSH0heDqEuxJ/OXNoPo/hX3gKq/8qmt2gV4QXJXBXF65pckpsAOukFnYR4EryGEPZs43t8/GhTwCV+gD0QeCK+iw/PK8wAq4uhQv5+RWj5wCVxAE
rqBD+j+m/OncCyKTwBUEgSsobnb1UWYVyCdwBUHgCoIgcAVB4AqCwBUEQeAKgsAVBIErCILAFQSBKwgCVxAEgSsIAlcQBK4gCFxBEASuIAhcQRC4giAokKv/`;
  // raw22/FONT (raw DEFLATE), SHA-256 129a095d5fc7453b371d17012f6a578cb51d4b06661102beea8ebaf1468578b0
  const FONT = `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`;
})();
