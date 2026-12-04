// =====================================================================
//  مطابقة مخزون فرع التوزيع (صادق النهاري) — مشترك بين لوحة الإدارة وصفحة مدير المصنع
//  كل البضاعة المضافة للفرع خلال فترة: تحويل مخزني من المصنع + مشتريات من البازل
//  جدول بالأصناف وصورها + مربع لكتابة الكمية المتبقية وقت المطابقة ← PDF مرتب للمحاسب
//  الاستخدام: Recon.mount(عنصر, { fetch: (from, to, branchId) => Promise<data>, today: 'YYYY-MM-DD', wa: رابط القروب })
// =====================================================================
(function () {
  const CSS = `
  .rc { display: flex; flex-direction: column; gap: 12px; }
  .rc-head { display: flex; align-items: center; gap: 12px; }
  .rc-head img { width: 52px; height: 52px; border-radius: 12px; object-fit: contain; background: #fff; border: 1px solid var(--line, #e6e1da); }
  .rc-head h3 { margin: 0; font-size: 18px; } .rc-head p { margin: 0; color: var(--muted, #6d645c); font-size: 13px; }
  .rc-ctl { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .rc-ctl label { display: flex; flex-direction: column; gap: 4px; font-size: 13px; color: var(--muted, #6d645c); }
  .rc-ctl input, .rc-ctl select { padding: 9px 10px; border: 1px solid var(--line, #ddd); border-radius: 10px; background: var(--surface, #fff); color: inherit; font: inherit; }
  .rc-ctl .full { grid-column: 1 / -1; }
  .rc-q { display: flex; flex-wrap: wrap; gap: 6px; }
  .rc-q button { border: 1px solid var(--line, #ddd); background: var(--bg, #f6f3ef); border-radius: 99px; padding: 6px 12px; font: inherit; font-size: 13px; color: inherit; cursor: pointer; }
  .rc-go { width: 100%; padding: 12px; border: 0; border-radius: 12px; background: #1d4ed8; color: #fff; font: inherit; font-weight: 700; font-size: 15px; cursor: pointer; }
  .rc-go:disabled { opacity: .6; }
  .rc-kpi { display: grid; grid-template-columns: repeat(auto-fit, minmax(130px, 1fr)); gap: 8px; }
  .rc-kpi > div { background: var(--bg, #f6f3ef); border-radius: 12px; padding: 10px 12px; }
  .rc-kpi > div > span, .rc-kpi small { display: block; font-size: 12px; color: var(--muted, #6d645c); } .rc-kpi > div > b { display: block; font-size: 17px; margin: 2px 0; }
  .rc-kpi .wide { grid-column: 1 / -1; }
  .rc-kpi .fz { box-shadow: inset 0 0 0 1.5px #1d4ed8; } .rc-kpi .bz { box-shadow: inset 0 0 0 1.5px #b45309; }
  .rc-kpi .bl { background: #1d4ed8; color: #fff; } .rc-kpi .bl span, .rc-kpi .bl small { color: rgba(255,255,255,.85); }
  .rc-sec { border-radius: 14px; overflow: hidden; border: 1.5px solid var(--sc); }
  .rc-sec h4 { margin: 0; padding: 10px 12px; background: var(--sc); color: #fff; font-size: 15px; display: flex; justify-content: space-between; gap: 8px; }
  .rc-sec h4 small { font-weight: 500; opacity: .9; }
  .rc-t { width: 100%; border-collapse: collapse; font-size: 14px; }
  .rc-t th { font-size: 12px; color: var(--muted, #6d645c); font-weight: 600; text-align: start; padding: 7px 8px; border-bottom: 1px solid var(--line, #e6e1da); }
  .rc-t td { padding: 7px 8px; border-bottom: 1px solid var(--line, #eee); vertical-align: middle; }
  .rc-t .n { text-align: center; white-space: nowrap; }
  .rc-it { display: flex; align-items: center; gap: 8px; } .rc-it img, .rc-it i { width: 40px; height: 40px; border-radius: 8px; object-fit: cover; flex: none; background: var(--bg, #f3f0ec); border: 1px solid var(--line, #e6e1da); }
  .rc-tw { overflow-x: auto; }
  .rc-t input { width: 72px; padding: 7px 4px; text-align: center; border: 2px solid #f59e0b; border-radius: 9px; background: #fffbeb; color: #1d1a17; font: inherit; font-weight: 700; }
  .rc-t input.bus { border-color: #1d4ed8; background: #eff6ff; }
  .rc-t input.note { width: 100%; min-width: 110px; text-align: start; font-weight: 400; border: 1px solid var(--line, #ddd); background: var(--surface, #fff); color: inherit; }
  .rc-st { font-weight: 700; white-space: nowrap; } .rc-st.ok { color: #15803d; } .rc-st.no { color: #b91c1c; } .rc-st small { font-weight: 500; }
  .rc-hint { font-size: 13px; color: var(--muted, #6d645c); margin: 0; }
  .rc-head img.rc-badge { height: 26px; width: auto; padding: 0; border-radius: 6px; vertical-align: middle; margin-inline-start: 6px; }
  .rc-head h3 { line-height: 1.4; }
  @media (max-width: 640px) {
    .rc-ctl { grid-template-columns: 1fr 1fr; }
    .rc-kpi { grid-template-columns: 1fr 1fr; }
    .rc-t.it thead { display: none; }
    .rc-t.it tr { display: grid; grid-template-columns: 1fr 1fr; gap: 8px 10px; padding: 10px; border-bottom: 1px solid var(--line, #eee); }
    .rc-t.it td { display: flex; flex-direction: column; gap: 3px; padding: 0; border: 0; text-align: start; }
    .rc-t.it td.n { align-items: flex-start; }
    .rc-t.it td[data-l]::before { content: attr(data-l); font-size: 11.5px; color: var(--muted, #6d645c); font-weight: 600; }
    .rc-t.it td:first-child { grid-column: 1 / -1; } .rc-t.it td:last-child { grid-column: 1 / -1; }
    .rc-t.it input { width: 100%; }
  }
  .rc-act { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .rc-act button { padding: 12px; border-radius: 12px; font: inherit; font-weight: 700; cursor: pointer; border: 1px solid var(--line, #ddd); background: var(--surface, #fff); color: inherit; }
  .rc-act .wa { background: #128c4b; color: #fff; border: 0; }
  .rc-moves { font-size: 13px; } .rc-moves summary { cursor: pointer; font-weight: 600; padding: 6px 0; }
  .rc-empty { text-align: center; color: var(--muted, #6d645c); padding: 18px 8px; }
  .rc-err { color: #b91c1c; font-size: 13px; min-height: 1em; }
  /* ---- PDF ---- */
  .rcp { position: fixed; left: -20000px; top: 0; width: 794px; background: #fff; color: #1d1a17; direction: rtl; padding: 40px 44px 36px; font-family: 'IBM Plex Sans Arabic', Tahoma, sans-serif; font-size: 13px; line-height: 1.55; }
  .rcp .ph { display: flex; align-items: center; gap: 14px; border-bottom: 3px solid #1d4ed8; padding-bottom: 12px; }
  .rcp .ph img { width: 72px; height: 72px; object-fit: contain; border-radius: 12px; border: 1px solid #e3e0dc; padding: 4px; background: #fff; }
  .rcp .ph h1 { margin: 0; font-family: 'Readex Pro', sans-serif; font-size: 21px; } .rcp .ph p { margin: 0; color: #6d645c; }
  .rcp .ph .t { color: #1d4ed8; font-weight: 700; font-size: 16px; }
  .rcp .ph .m { margin-inline-start: auto; text-align: left; font-size: 11.5px; color: #6d645c; }
  .rcp .per { display: flex; gap: 10px; margin: 12px 0; }
  .rcp .per { flex-wrap: wrap; } .rcp .per div { flex: 1 1 22%; background: #f4f1ee; border-radius: 10px; padding: 8px 12px; } .rcp .per .wide { flex: 1 1 100%; }
  .rcp .per span { display: block; font-size: 11px; color: #6d645c; } .rcp .per b { font-size: 15px; font-family: 'Readex Pro', sans-serif; }
  .rcp .per .fz { border: 1.5px solid #1d4ed8; background: #fff; } .rcp .per .bz { border: 1.5px solid #b45309; background: #fff; }
  .rcp .ph img.bdg { height: 30px; width: auto; padding: 0; border: 0; vertical-align: middle; border-radius: 6px; margin-inline-start: 6px; }
  .rcp th.n { white-space: normal; }
  .rcp table { table-layout: fixed; } .rcp th { line-height: 1.3; }
  .rcp .stp { font-weight: 700; font-size: 11.5px; } .rcp .stp.ok { color: #15803d; } .rcp .stp.no { color: #b91c1c; }
  .rcp .chk { display: flex; align-items: center; gap: 4px; font-size: 11px; margin: 2px auto; width: 82px; white-space: nowrap; } .rcp .chk i { width: 11px; height: 11px; border: 1.5px solid #64748b; border-radius: 3px; display: inline-block; }
  .rcp td.nt { font-size: 11.5px; }
  .rcp .per .bl { background: #1d4ed8; color: #fff; } .rcp .per .bl span { color: rgba(255,255,255,.85); }
  .rcp h2 { font-family: 'Readex Pro', sans-serif; font-size: 15px; margin: 16px 0 0; padding: 8px 12px; color: #fff; border-radius: 10px 10px 0 0; display: flex; justify-content: space-between; }
  .rcp h2 small { font-weight: 500; font-size: 12px; }
  .rcp table { width: 100%; border-collapse: collapse; }
  .rcp th { background: #f1f5f9; font-size: 11.5px; padding: 6px 6px; text-align: right; border: 1px solid #dfe3e8; }
  .rcp td { padding: 5px 6px; border: 1px solid #e3e6ea; }
  .rcp .n { text-align: center; white-space: nowrap; font-family: 'Readex Pro', sans-serif; }
  .rcp .pi { display: flex; align-items: center; gap: 8px; } .rcp .pi img, .rcp .pi i { width: 38px; height: 38px; border-radius: 7px; object-fit: cover; border: 1px solid #e3e0dc; flex: none; background: #f6f3ef; }
  .rcp .box { display: inline-flex; align-items: center; justify-content: center; min-width: 58px; height: 26px; border: 1.5px solid #94a3b8; border-radius: 6px; background: #fff; font-weight: 700; }
  .rcp .box.f { border-color: #f59e0b; background: #fffbeb; }
  .rcp tr.tt td { background: #f8fafc; font-weight: 700; }
  .rcp .sign { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; margin-top: 30px; text-align: center; font-size: 12.5px; }
  .rcp .sign div { border-top: 1.5px dashed #94a3b8; padding-top: 6px; }
  .rcp .foot { display: flex; justify-content: space-between; margin-top: 18px; font-size: 11.5px; color: #6d645c; }
  .rcp .mv td { font-size: 11.5px; }`;
  const SRC = { factory: ['من مخزن المصنع (تحويل مخزني)', '#1d4ed8'], bazel: ['مشتريات من البازل', '#b45309'] };
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const NF = new Intl.NumberFormat('en-US', { maximumFractionDigits: 2 });
  const m = n => NF.format(Math.round((Number(n) || 0) * 100) / 100);
  const pn = v => { v = String(v ?? '').trim().replace(/[٠-٩]/g, d => '٠١٢٣٤٥٦٧٨٩'.indexOf(d)).replace(/[٫,]/g, '.'); return v === '' ? null : (isNaN(Number(v)) ? NaN : Number(v)); };
  const hij = d => new Intl.DateTimeFormat('ar-SA-u-ca-islamic-umalqura-nu-latn', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(d + 'T00:00:00Z'));
  const gre = d => new Intl.DateTimeFormat('ar-SA-u-ca-gregory-nu-latn', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(d + 'T00:00:00Z'));
  const nowTxt = () => new Intl.DateTimeFormat('ar-SA-u-nu-latn-ca-gregory', { timeZone: 'Asia/Riyadh', day: 'numeric', month: 'long', year: 'numeric', hour: 'numeric', minute: '2-digit' }).format(new Date());
  const iso = d => d.toISOString().slice(0, 10);
  const addD = (s, n) => { const d = new Date(s + 'T00:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return iso(d); };
  const mStart = s => s.slice(0, 8) + '01';
  const prevMonth = s => { const d = new Date(mStart(s) + 'T00:00:00Z'); d.setUTCDate(0); return [mStart(iso(d)), iso(d)]; };
  const key = l => l.src + '|' + l.name;
  function inject() { if (document.getElementById('rc-css')) return; const st = document.createElement('style'); st.id = 'rc-css'; st.textContent = CSS; document.head.appendChild(st); }

  const R = { el: null, opt: null, from: null, to: null, bid: null, data: null, acc: {}, bus: {}, note: {}, busy: false, err: '' };
  // لكل صنف: العدد المتبقي في برنامج المحاسبة + المطابقة مع الباص (العدد الفعلي) ← مطابق / غير مطابق + ملاحظة
  function lineCalc(l) {
    const k = key(l), a = pn(R.acc[k]), b = pn(R.bus[k]), q = Number(l.qty) || 0;
    const bad = (a != null && isNaN(a)) || (b != null && isNaN(b));
    const st = bad ? 'err' : a == null || b == null ? null : Math.abs(a - b) < 0.0005 ? 'ok' : 'no';
    return { q, a, b, st, diff: st === 'no' ? Math.round((b - a) * 1000) / 1000 : 0, note: R.note[k] || '' };
  }
  function totals(ls) {
    const t = { n: ls.length, q: 0, price: 0, ok: 0, no: 0 };
    for (const l of ls) { const c = lineCalc(l); t.q += c.q; t.price += Number(l.price) || 0; if (c.st === 'ok') t.ok++; if (c.st === 'no') t.no++; }
    return t;
  }
  const stHtml = c => c.st === 'ok' ? '<span class="rc-st ok">✓ مطابق</span>' : c.st === 'no' ? `<span class="rc-st no">✗ غير مطابق <small>(${c.diff > 0 ? '+' : ''}${m(c.diff)})</small></span>` : c.st === 'err' ? '<span class="rc-st no">اكتب رقماً</span>' : '<span class="rc-st">—</span>';
  const nameBadge = (br, cls) => `${esc(br.name)}${br.badge ? ` <img class="${cls}" src="${esc(br.badge)}" alt="">` : ''}`;
  function kpis(D) {
    const ls = D.lines || [], f = totals(ls.filter(l => l.src === 'factory')), z = totals(ls.filter(l => l.src === 'bazel')), T = totals(ls);
    return { f, z, T, html: `<div class="rc-kpi">
      <div class="wide"><span>الفترة</span><b>${esc(gre(D.from))} — ${esc(gre(D.to))}</b><small>${esc(hij(D.from))} — ${esc(hij(D.to))}</small></div>
      <div class="fz"><span>${SRC.factory[0]}</span><b>${f.n} صنف · ${m(f.q)}</b><small>عدد الأصناف · الكمية</small></div>
      <div class="bz"><span>${SRC.bazel[0]}</span><b>${z.n} صنف · ${m(z.q)}</b><small>عدد الأصناف · الكمية</small></div>
      <div class="bl"><span>قيمة الكمية بسعر البيع</span><b>${m(T.price)}</b><small>${T.n} صنف · ${m(T.q)}</small></div>
      ${T.ok || T.no ? `<div class="rc-x"><span>نتيجة المطابقة</span><b><span class="rc-st ok">مطابق ${T.ok}</span> · <span class="rc-st no">غير مطابق ${T.no}</span></b><small>${T.ok + T.no} صنف تمت مطابقته</small></div>` : ''}</div>` };
  }
  function render() {
    const D = R.data, el = R.el;
    const dists = D && D.dists && D.dists.length > 1 ? D.dists : null;
    let h = `<div class="rc">
      <div class="rc-ctl">
        ${dists ? `<label class="full">فرع التوزيع<select data-rc="bid">${dists.map(x => `<option value="${x.id}"${x.id === (R.bid || (D.branch || {}).id) ? ' selected' : ''}>${esc(x.name)}</option>`).join('')}</select></label>` : ''}
        <label>من تاريخ<input type="date" data-rc="from" value="${R.from}" max="${R.opt.today}"></label>
        <label>إلى تاريخ<input type="date" data-rc="to" value="${R.to}" max="${R.opt.today}"></label>
      </div>
      <div class="rc-q"><button data-rcq="m">هذا الشهر</button><button data-rcq="p">الشهر الماضي</button><button data-rcq="7">آخر 7 أيام</button><button data-rcq="30">آخر 30 يوماً</button></div>
      <button class="rc-go" data-rcgo="1"${R.busy ? ' disabled' : ''}>${R.busy ? 'جارٍ التحميل…' : 'عرض تقرير المطابقة'}</button>
      <p class="rc-err" role="alert">${esc(R.err)}</p>`;
    if (D && !R.busy) {
      const ls = D.lines || [];
      h += `<div class="rc-head">${D.branch.logo ? `<img src="${esc(D.branch.logo)}" alt="">` : ''}<div><h3>${nameBadge(D.branch, 'rc-badge')}</h3><p>البضاعة المضافة خلال الفترة</p></div></div>`;
      if (!ls.length) h += '<p class="rc-empty">لا توجد بضاعة مضافة لفرع التوزيع خلال هذه الفترة.</p>';
      else {
        h += kpis(D).html + `<p class="rc-hint">اكتب لكل صنف <b>العدد المتبقي في برنامج المحاسبة</b> و<b>العدد الفعلي في الباص</b> ليظهر مطابق أو غير مطابق (اختياري). الخانات الفارغة تُطبع مربعات فارغة في التقرير.</p>`;
        for (const s of ['factory', 'bazel']) {
          const arr = ls.filter(l => l.src === s); if (!arr.length) continue; const x = totals(arr);
          h += `<div class="rc-sec" style="--sc:${SRC[s][1]}"><h4>${SRC[s][0]}<small>${arr.length} صنف · ${m(x.q)}</small></h4><div class="rc-tw">
            <table class="rc-t it"><thead><tr><th>الصنف</th><th class="n">الكمية المضافة</th><th class="n">المتبقي في برنامج المحاسبة</th><th class="n">المطابقة مع الباص</th><th class="n">مطابق / غير مطابق</th><th>الملاحظات</th></tr></thead><tbody>
            ${arr.map(l => { const k = key(l), c = lineCalc(l); return `<tr><td><div class="rc-it">${l.image ? `<img src="${esc(l.image)}" alt="">` : '<i></i>'}<span>${esc(l.name)}</span></div></td>
              <td class="n" data-l="الكمية المضافة"><b>${m(c.q)}</b></td>
              <td class="n" data-l="المتبقي في برنامج المحاسبة"><input inputmode="decimal" dir="ltr" data-rca="${esc(k)}" value="${esc(R.acc[k] || '')}" placeholder="—" aria-label="المتبقي في برنامج المحاسبة: ${esc(l.name)}"></td>
              <td class="n" data-l="المطابقة مع الباص"><input class="bus" inputmode="decimal" dir="ltr" data-rcb="${esc(k)}" value="${esc(R.bus[k] || '')}" placeholder="—" aria-label="العدد في الباص: ${esc(l.name)}"></td>
              <td class="n" data-l="مطابق / غير مطابق" data-rcs="${esc(k)}">${stHtml(c)}</td>
              <td data-l="الملاحظات"><input class="note" data-rcn="${esc(k)}" value="${esc(R.note[k] || '')}" maxlength="80" aria-label="ملاحظة: ${esc(l.name)}"></td></tr>`; }).join('')}</tbody></table></div></div>`;
        }
        h += `<div class="rc-act"><button class="wa" data-rcpdf="send">إرسال PDF</button><button data-rcpdf="dl">تنزيل PDF</button></div>
          ${(D.moves || []).length ? `<details class="rc-moves"><summary>حركات الإضافة خلال الفترة (${D.moves.length})</summary><table class="rc-t"><tbody>
            ${D.moves.map(x => `<tr><td>${esc(gre(x.d))}</td><td>${x.src === 'factory' ? 'تحويل من المصنع' : esc(x.ref || 'مشتريات البازل')}</td><td class="n">${m(x.qty)}</td></tr>`).join('')}</tbody></table></details>` : ''}`;
      }
    }
    el.innerHTML = h + '</div>';
  }
  function refreshCalc() {
    const D = R.data; if (!D) return; const ls = D.lines || [];
    for (const l of ls) { const td = [...R.el.querySelectorAll('[data-rcs]')].find(x => x.dataset.rcs === key(l)); if (td) td.innerHTML = stHtml(lineCalc(l)); }
    const k = R.el.querySelector('.rc-kpi'); if (k) k.outerHTML = kpis(D).html;
  }
  async function go() {
    if (R.busy) return;
    if (!R.from || !R.to || R.from > R.to) { R.err = 'حدد الفترة: من تاريخ إلى تاريخ'; return render(); }
    R.busy = true; R.err = ''; render();
    try { const d = await R.opt.fetch(R.from, R.to, R.bid); if (!R.bid && d.branch) R.bid = d.branch.id; R.data = d; }
    catch (e) { R.err = (e && e.message) || 'تعذّر تحميل التقرير'; }
    R.busy = false; render();
  }
  // ---------- PDF ----------
  function pdfHtml() {
    const D = R.data, ls = D.lines || [], K = kpis(D), by = D.by || '', ti = D.title || '';
    let n = 0;
    const box = v => v == null ? '<span class="box"></span>' : `<span class="box f">${isNaN(v) ? '' : m(v)}</span>`;
    const stP = c => c.st === 'ok' ? '<span class="stp ok">✓ مطابق</span>' : c.st === 'no' ? `<span class="stp no">✗ غير مطابق (${c.diff > 0 ? '+' : ''}${m(c.diff)})</span>` : '<span class="chk"><i></i> مطابق</span><span class="chk"><i></i> غير مطابق</span>';
    let h = `<div class="ph">${D.branch.logo ? `<img src="${esc(D.branch.logo)}" alt="">` : ''}<div><h1>${nameBadge(D.branch, 'bdg')}</h1><p class="t">مطابقة مخزون فرع التوزيع</p><p>البضاعة المضافة خلال الفترة: تحويل مخزني من المصنع ومشتريات من البازل</p></div>
        <div class="m">تاريخ الإصدار<br>${esc(nowTxt())}</div></div>
      <div class="per">
        <div class="wide"><span>الفترة</span><b>${esc(gre(D.from))} — ${esc(gre(D.to))}</b><span>${esc(hij(D.from))} — ${esc(hij(D.to))}</span></div>
        <div class="fz"><span>${SRC.factory[0]}</span><b>${K.f.n} صنف · ${m(K.f.q)}</b><span>عدد الأصناف · الكمية</span></div>
        <div class="bz"><span>${SRC.bazel[0]}</span><b>${K.z.n} صنف · ${m(K.z.q)}</b><span>عدد الأصناف · الكمية</span></div>
        <div class="bl"><span>قيمة الكمية بسعر البيع</span><b>${m(K.T.price)}</b><span>${K.T.n} صنف · ${m(K.T.q)}</span></div></div>`;
    for (const s of ['factory', 'bazel']) {
      const arr = ls.filter(l => l.src === s); if (!arr.length) continue; const x = totals(arr);
      h += `<h2 style="background:${SRC[s][1]}">${SRC[s][0]}<small>${arr.length} صنف · الكمية ${m(x.q)}</small></h2>
        <table><colgroup><col style="width:28px"><col><col style="width:64px"><col style="width:84px"><col style="width:84px"><col style="width:120px"><col style="width:112px"></colgroup>
        <thead><tr><th class="n">#</th><th>الصنف</th><th class="n">الكمية المضافة</th><th class="n">العدد المتبقي في برنامج المحاسبة</th><th class="n">المطابقة مع الباص</th><th class="n">مطابق / غير مطابق</th><th>الملاحظات</th></tr></thead><tbody>
        ${arr.map(l => { const c = lineCalc(l); return `<tr><td class="n">${++n}</td><td><div class="pi">${l.image ? `<img src="${esc(l.image)}" alt="">` : '<i></i>'}<span>${esc(l.name)}</span></div></td>
          <td class="n"><b>${m(c.q)}</b></td><td class="n">${box(c.a)}</td><td class="n">${box(c.b)}</td><td class="n">${stP(c)}</td><td class="nt">${esc(c.note)}</td></tr>`; }).join('')}
        <tr class="tt"><td></td><td>المجموع</td><td class="n">${m(x.q)}</td><td></td><td></td><td class="n">${x.ok || x.no ? `<span style="font-size:11px">مطابق ${x.ok}<br>غير مطابق ${x.no}</span>` : ''}</td><td></td></tr></tbody></table>`;
    }
    if ((D.moves || []).length) h += `<h2 style="background:#475569">حركات الإضافة خلال الفترة<small>${D.moves.length} حركة</small></h2><table class="mv"><thead><tr><th>التاريخ</th><th>الهجري</th><th>المصدر</th><th class="n">الكمية</th></tr></thead><tbody>
      ${D.moves.map(x => `<tr><td>${esc(gre(x.d))}</td><td>${esc(hij(x.d))}</td><td>${x.src === 'factory' ? 'تحويل مخزني من المصنع' : esc(x.ref || 'مشتريات من البازل')}</td><td class="n">${m(x.qty)}</td></tr>`).join('')}</tbody></table>`;
    h += `<div class="sign"><div>مدير المصنع</div><div>المندوب</div><div>المحاسب</div></div>
      <div class="foot"><span>صدرت بواسطة: <b>${esc(by)}</b>${ti && ti !== by ? ' — ' + esc(ti) : ''}</span><span>برنامج إدارة مبيعات الفروع</span></div>`;
    return h;
  }
  const LIBS = ['https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js', 'https://cdn.jsdelivr.net/npm/jspdf@2.5.1/dist/jspdf.umd.min.js'];
  const loadScript = src => new Promise((ok, no) => { if ([...document.scripts].some(s => s.src === src)) return ok(); const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = () => no(new Error('تعذّر تحميل أداة PDF. تحقق من الاتصال بالإنترنت.')); document.head.appendChild(s); });
  async function toPdf(html, fileName) {
    for (const s of LIBS) await loadScript(s);
    const el = document.createElement('div'); el.className = 'rcp'; el.innerHTML = html; document.body.appendChild(el);
    try {
      if (document.fonts && document.fonts.ready) await document.fonts.ready;
      await Promise.all([...el.querySelectorAll('img')].map(i => i.complete ? 0 : new Promise(r => { i.onload = i.onerror = r; })));
      const SCALE = 2, W = 794, PAGE = Math.round(W * 297 / 210), TOP = 36, BOT = 46;
      const canvas = await window.html2canvas(el, { scale: SCALE, backgroundColor: '#ffffff', useCORS: true, logging: false });
      const t0 = el.getBoundingClientRect().top, cuts = [...el.querySelectorAll('tr, h2, .per, .sign')].map(e => Math.round(e.getBoundingClientRect().bottom - t0)).sort((a, b) => a - b);
      const H = el.offsetHeight, pages = []; let y = 0;
      while (y < H - 2) { const lim = y + PAGE - BOT - (pages.length ? TOP : 0); if (lim >= H) { pages.push([y, H]); break; } let c = 0; for (const x of cuts) if (x > y + 80 && x <= lim) c = x; if (!c) c = lim; pages.push([y, c]); y = c; }
      const { jsPDF } = window.jspdf, pdf = new jsPDF({ unit: 'mm', format: 'a4', compress: true }), mm = 210 / W;
      pages.forEach(([a, b], i) => {
        if (i) pdf.addPage();
        const p = document.createElement('canvas'); p.width = canvas.width; p.height = Math.ceil((b - a) * SCALE);
        const ctx = p.getContext('2d'); ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, p.width, p.height); ctx.drawImage(canvas, 0, a * SCALE, canvas.width, p.height, 0, 0, p.width, p.height);
        pdf.addImage(p.toDataURL('image/jpeg', 0.9), 'JPEG', 0, (i ? TOP : 0) * mm, 210, (b - a) * mm);
        if (pages.length > 1) { pdf.setFontSize(9); pdf.setTextColor(150); pdf.text(`${i + 1} / ${pages.length}`, 105, 290, { align: 'center' }); }
      });
      return new File([pdf.output('blob')], fileName.replace(/[\\/:*?"<>|]/g, '-'), { type: 'application/pdf' });
    } finally { el.remove(); }
  }
  async function pdf(mode, btn) {
    const txt = btn.textContent; btn.disabled = true; btn.textContent = 'جارٍ تجهيز التقرير…';
    let f; try { f = await toPdf(pdfHtml(), `مطابقة مخزون ${R.data.branch.name} ${R.data.from} - ${R.data.to}.pdf`); } catch (e) { R.err = (e && e.message) || 'تعذّر تجهيز التقرير'; }
    btn.disabled = false; btn.textContent = txt; if (!f) return render();
    if (mode === 'send' && navigator.canShare && navigator.canShare({ files: [f] })) { try { await navigator.share({ files: [f], title: 'مطابقة مخزون فرع التوزيع' }); return; } catch (e) { if (e.name === 'AbortError') return; } }
    const url = URL.createObjectURL(f), a = document.createElement('a'); a.href = url; a.download = f.name; document.body.appendChild(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(url), 60000);
    if (mode === 'send' && R.opt.wa) window.open(R.opt.wa, '_blank', 'noopener');
  }
  function bind() {
    R.el.addEventListener('click', e => {
      const b = e.target.closest('button'); if (!b || !R.el.contains(b)) return; const d = b.dataset;
      if (d.rcq) { const t = R.opt.today; if (d.rcq === 'm') { R.from = mStart(t); R.to = t; } else if (d.rcq === 'p') { [R.from, R.to] = prevMonth(t); } else { R.from = addD(t, -(Number(d.rcq) - 1)); R.to = t; } return go(); }
      if (d.rcgo) return go();
      if (d.rcpdf) return pdf(d.rcpdf, b);
    });
    R.el.addEventListener('input', e => {
      const t = e.target;
      if (t.dataset.rca != null) { R.acc[t.dataset.rca] = t.value; return refreshCalc(); }
      if (t.dataset.rcb != null) { R.bus[t.dataset.rcb] = t.value; return refreshCalc(); }
      if (t.dataset.rcn != null) { R.note[t.dataset.rcn] = t.value; return; }
      if (t.dataset.rc === 'from') R.from = t.value; if (t.dataset.rc === 'to') R.to = t.value;
    });
    R.el.addEventListener('change', e => { if (e.target.dataset.rc === 'bid') { R.bid = Number(e.target.value); R.acc = {}; R.bus = {}; R.note = {}; go(); } });
  }
  window.Recon = {
    mount(el, opt) {
      inject(); const fresh = R.el !== el; R.el = el; R.opt = opt;
      if (!R.from) { R.from = mStart(opt.today); R.to = opt.today; }
      if (fresh) bind();
      render(); if (!R.data) go();
    }
  };
})();
