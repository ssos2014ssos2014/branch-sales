// =====================================================================
//  سند التحصيل — مشترك بين لوحة الإدارة وصفحة الفرع وصفحة المصنع
//  سند مرتب وملون: قيمة الدفعة، من (الدافع بشعاره إن كان من فروعنا، وإلا اسمه فقط) إلى (الفرع المستلم بشعاره)
//  التاريخ هجري وميلادي، طريقة الدفع، الملاحظة، صدر بواسطة — بدون أي رصيد متبقٍ
//  Receipt.html(r) · Receipt.pdf(r) · Receipt.send(r, btn, wa) · Receipt.download(r, btn)
//  r = { no, date, amount, cash, bank, card, from: {name, logo, badge}, to: {name, logo, badge}, note, by, title } أو مصفوفة سندات
// =====================================================================
(function () {
  const CSS = `
  .rcpt { direction: rtl; background: #fff; color: #1d1a17; font-family: 'IBM Plex Sans Arabic', Tahoma, sans-serif; border-radius: 18px; overflow: hidden; border: 1.5px solid #cfe7d6; box-shadow: 0 4px 18px rgba(21,128,61,.10); }
  .rcpt + .rcpt { margin-top: 18px; }
  .rcpt .top { background: #15803d; background-image: linear-gradient(135deg, #15803d, #0f6b33); color: #fff; padding: 16px 18px; display: flex; align-items: center; gap: 12px; }
  .rcpt .top .lg { width: 58px; height: 58px; border-radius: 14px; background: #fff; object-fit: contain; padding: 3px; flex: none; }
  .rcpt .top h3 { margin: 0; font-family: 'Readex Pro', sans-serif; font-size: 19px; line-height: 1.3; }
  .rcpt .top p { margin: 2px 0 0; font-size: 12.5px; color: rgba(255,255,255,.88); }
  .rcpt .top .no { margin-inline-start: auto; text-align: center; background: rgba(255,255,255,.16); border: 1px solid rgba(255,255,255,.35); border-radius: 12px; padding: 6px 12px; flex: none; }
  .rcpt .top .no b { display: block; font-family: 'Readex Pro', sans-serif; font-size: 17px; color: #fff; direction: ltr; unicode-bidi: isolate; } .rcpt .top .no span { font-size: 11px; color: rgba(255,255,255,.85); }
  .rcpt .body { padding: 14px 18px 16px; display: grid; gap: 12px; }
  .rcpt .dates { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .rcpt .dates div { background: #f4f1ee; border-radius: 12px; padding: 8px 12px; } .rcpt .dates span { display: block; font-size: 11px; color: #6d645c; } .rcpt .dates b { font-size: 14.5px; }
  .rcpt .amt { text-align: center; background: #ecfdf3; border: 2px dashed #22a05a; border-radius: 16px; padding: 12px; }
  .rcpt .amt span { display: block; font-size: 13px; color: #15803d; font-weight: 700; } .rcpt .amt b { font-family: 'Readex Pro', sans-serif; font-size: 34px; color: #0f5f2e; letter-spacing: .5px; } .rcpt .amt small { font-size: 15px; color: #15803d; margin-inline-start: 6px; }
  .rcpt .ft { display: grid; grid-template-columns: 1fr 34px 1fr; align-items: center; gap: 6px; }
  .rcpt .pt { border: 1.5px solid #e6e1da; border-radius: 14px; padding: 10px; display: flex; align-items: center; gap: 10px; min-height: 64px; }
  .rcpt .pt.to { border-color: #9fd4b1; background: #f6fbf8; }
  .rcpt .pt img.l { width: 44px; height: 44px; border-radius: 10px; object-fit: contain; border: 1px solid #ece7e1; background: #fff; flex: none; }
  .rcpt .pt img.bd { height: 22px; width: auto; border-radius: 5px; vertical-align: middle; margin-inline-start: 4px; }
  .rcpt .pt span { display: block; font-size: 11px; color: #6d645c; } .rcpt .pt b { font-size: 14.5px; line-height: 1.35; }
  .rcpt .arr { text-align: center; font-size: 22px; color: #15803d; font-weight: 700; }
  .rcpt .mth { display: flex; flex-wrap: wrap; gap: 6px; } .rcpt .mth span { border-radius: 99px; padding: 5px 12px; font-size: 13px; font-weight: 600; }
  .rcpt .mth .c { background: #dcfce7; color: #166534; } .rcpt .mth .k { background: #dbeafe; color: #1e40af; } .rcpt .mth .s { background: #ede9fe; color: #5b21b6; }
  .rcpt .nt { background: #fffbeb; border-radius: 10px; padding: 8px 12px; font-size: 13px; color: #78350f; }
  .rcpt .sg { display: flex; justify-content: space-between; align-items: flex-end; gap: 10px; font-size: 12px; color: #6d645c; border-top: 1px dashed #d6d0c8; padding-top: 10px; }
  .rcpt .sg .line { min-width: 150px; text-align: center; } .rcpt .sg .line i { display: block; border-bottom: 1.5px solid #94a3b8; height: 24px; margin-bottom: 4px; }
  .rcp-pdf { position: fixed; left: -20000px; top: 0; width: 794px; background: #fff; padding: 34px 40px; }
  .rcp-pdf .rcpt { box-shadow: none; }`;
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const NF = new Intl.NumberFormat('en-US', { minimumFractionDigits: 0, maximumFractionDigits: 2 });
  const m = n => NF.format(Math.round((Number(n) || 0) * 100) / 100);
  const hij = d => new Intl.DateTimeFormat('ar-SA-u-ca-islamic-umalqura-nu-latn', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(d + 'T00:00:00Z'));
  const gre = d => new Intl.DateTimeFormat('ar-SA-u-ca-gregory-nu-latn', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(d + 'T00:00:00Z'));
  const nowTxt = () => new Intl.DateTimeFormat('ar-SA-u-nu-latn-ca-gregory', { timeZone: 'Asia/Riyadh', day: 'numeric', month: 'long', year: 'numeric', hour: 'numeric', minute: '2-digit' }).format(new Date());
  function inject() { if (document.getElementById('rcpt-css')) return; const st = document.createElement('style'); st.id = 'rcpt-css'; st.textContent = CSS; document.head.appendChild(st); }
  const party = (p, cls, lbl) => `<div class="pt ${cls}">${p && p.logo ? `<img class="l" src="${esc(p.logo)}" alt="">` : ''}<div><span>${lbl}</span><b>${esc((p && p.name) || 'غير محدد')}${p && p.badge ? `<img class="bd" src="${esc(p.badge)}" alt="">` : ''}</b></div></div>`;
  function one(r) {
    const ms = [['c', 'نقدي', r.cash], ['k', 'تحويل بنكي', r.bank], ['s', 'شبكة', r.card]].filter(x => Number(x[2]) > 0);
    return `<div class="rcpt"><div class="top">${r.to && r.to.logo ? `<img class="lg" src="${esc(r.to.logo)}" alt="">` : ''}
        <div><h3>سند تحصيل</h3><p>${esc((r.to && r.to.name) || '')}</p></div>${r.no != null && r.no !== '' ? `<div class="no"><span>رقم السند</span><b>${esc(r.no)}</b></div>` : ''}</div>
      <div class="body">
        <div class="dates"><div><span>التاريخ الميلادي</span><b>${esc(gre(r.date))}</b></div><div><span>التاريخ الهجري</span><b>${esc(hij(r.date))}</b></div></div>
        <div class="amt"><span>قيمة الدفعة المستلمة</span><b>${m(r.amount)}</b><small>ريال</small></div>
        <div class="ft">${party(r.from, 'from', 'استلمنا من')}<div class="arr">←</div>${party(r.to, 'to', 'إلى')}</div>
        ${ms.length ? `<div class="mth">${ms.map(x => `<span class="${x[0]}">${x[1]}: ${m(x[2])} ريال</span>`).join('')}</div>` : ''}
        ${r.note ? `<div class="nt">ملاحظة: ${esc(r.note)}</div>` : ''}
        <div class="sg"><span>صدر بواسطة: <b>${esc(r.by || '')}</b>${r.title && r.title !== r.by ? ' — ' + esc(r.title) : ''}<br>${esc(nowTxt())}</span><span class="line"><i></i>توقيع المستلم</span></div>
      </div></div>`;
  }
  const html = r => { inject(); return (Array.isArray(r) ? r : [r]).map(one).join(''); };
  const LIBS = ['https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js', 'https://cdn.jsdelivr.net/npm/jspdf@2.5.1/dist/jspdf.umd.min.js'];
  const loadScript = src => new Promise((ok, no) => { if ([...document.scripts].some(s => s.src === src) && (src.includes('html2canvas') ? window.html2canvas : window.jspdf)) return ok(); const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = () => no(new Error('تعذّر تحميل أداة PDF. تحقق من الاتصال بالإنترنت.')); document.head.appendChild(s); });
  async function pdf(r) {
    for (const s of LIBS) await loadScript(s);
    const list = Array.isArray(r) ? r : [r], el = document.createElement('div'); el.className = 'rcp-pdf'; el.innerHTML = html(list); document.body.appendChild(el);
    try {
      if (document.fonts && document.fonts.ready) await document.fonts.ready;
      await Promise.all([...el.querySelectorAll('img')].map(i => i.complete ? 0 : new Promise(k => { i.onload = i.onerror = k; })));
      const SCALE = 2, W = 794, PAGE = Math.round(W * 297 / 210);
      const canvas = await window.html2canvas(el, { scale: SCALE, backgroundColor: '#ffffff', useCORS: true, logging: false });
      const t0 = el.getBoundingClientRect().top, cuts = [...el.querySelectorAll('.rcpt')].map(e => Math.round(e.getBoundingClientRect().bottom - t0 + 9));
      const H = el.offsetHeight, pages = []; let y = 0;
      while (y < H - 2) { const lim = y + PAGE; if (lim >= H) { pages.push([y, H]); break; } let c = 0; for (const x of cuts) if (x > y + 60 && x <= lim) c = x; if (!c) c = lim; pages.push([y, c]); y = c; }
      const { jsPDF } = window.jspdf, doc = new jsPDF({ unit: 'mm', format: 'a4', compress: true }), mm = 210 / W;
      pages.forEach(([a, b], i) => {
        if (i) doc.addPage();
        const p = document.createElement('canvas'); p.width = canvas.width; p.height = Math.ceil((b - a) * SCALE);
        const ctx = p.getContext('2d'); ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, p.width, p.height); ctx.drawImage(canvas, 0, a * SCALE, canvas.width, p.height, 0, 0, p.width, p.height);
        doc.addImage(p.toDataURL('image/jpeg', 0.92), 'JPEG', 0, 0, 210, (b - a) * mm);
      });
      const f = list[0], name = `سند تحصيل ${f.no || ''} ${(f.from && f.from.name) || ''} ${f.date}.pdf`.replace(/\s+/g, ' ').replace(/[\\/:*?"<>|]/g, '-');
      return new File([doc.output('blob')], name, { type: 'application/pdf' });
    } finally { el.remove(); }
  }
  async function run(r, btn, mode, wa) {
    const txt = btn ? btn.textContent : ''; if (btn) { btn.disabled = true; btn.textContent = 'جارٍ تجهيز السند…'; }
    let f, err; try { f = await pdf(r); } catch (e) { err = e; }
    if (btn) { btn.disabled = false; btn.textContent = txt; }
    if (!f) { alert((err && err.message) || 'تعذّر تجهيز السند'); return; }
    if (mode === 'send' && navigator.canShare && navigator.canShare({ files: [f] })) { try { await navigator.share({ files: [f], title: 'سند تحصيل' }); return; } catch (e) { if (e.name === 'AbortError') return; } }
    const url = URL.createObjectURL(f), a = document.createElement('a'); a.href = url; a.download = f.name; document.body.appendChild(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(url), 60000);
    if (mode === 'send' && wa) window.open(wa, '_blank', 'noopener');
  }
  window.Receipt = { html, pdf, send: (r, btn, wa) => run(r, btn, 'send', wa), download: (r, btn) => run(r, btn, 'dl') };
})();
