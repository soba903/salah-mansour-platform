// يتحط في Google Apps Script بس، مش في الموقع
const ADMIN_PASSWORD = "805697"; // كلمة سر المستر، غيّرها من هنا
function doPost(e) {
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try { return out(handle(JSON.parse(e.postData.contents))); }
  finally { lock.releaseLock(); }
}
function out(o) { return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON); }
function tab(name) { const s = SpreadsheetApp.getActiveSpreadsheet(); return s.getSheetByName(name) || s.insertSheet(name); }
function rows(name) { const t = tab(name); return t.getLastRow() ? t.getDataRange().getValues() : []; }
const text = v => "'" + String(v || "").slice(0, 200);
function hash(pass, salt) {
  let h = salt + pass;
  for (let i = 0; i < 100; i++) h = Utilities.base64Encode(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, h + salt, Utilities.Charset.UTF_8));
  return h;
}
function blocked(key) {
  const c = CacheService.getScriptCache(), n = Number(c.get(key) || 0);
  return { yes: n >= 8, fail: () => c.put(key, String(n + 1), 900) };
}
const prices = () => Object.fromEntries(rows("prices"));
const videos = () => rows("videos").map(r => ({ id: r[0], grade: r[1], term: r[2], title: r[3], url: r[4] }));
// أعمدة الطالب: رقمه، التاريخ، الاسم، السنة، الترم، ولي الأمر، رقم العملية، دفع، salt، hash
const info = r => ({ phone: String(r[0]), date: r[1], name: r[2], grade: r[3], term: r[4], parentPhone: String(r[5]), payRef: String(r[6]), paid: r[7] === true, plan: String(r[10] || "") });
function mine(r) {
  const s = info(r);
  return { ok: true, student: s, price: prices()[s.grade] || "", videos: s.paid ? videos().filter(v => v.grade === s.grade && v.term === s.term) : [] };
}
function handle(d) {
  const students = rows("students");
  const find = phone => students.findIndex(r => String(r[0]) === String(phone));
  const phoneOk = p => /^01[0125]\d{8}$/.test(p);
  if (d.action === "prices") return { ok: true, prices: prices() };
  if (d.action === "register") {
    if (!d.name || !d.grade || !d.term || !phoneOk(d.studentPhone) || !phoneOk(d.parentPhone) || String(d.pass || "").length < 6) return { ok: false };
    if (find(d.studentPhone) >= 0) return { ok: false, error: "exists" };
    const salt = Utilities.getUuid();
    tab("students").appendRow([text(d.studentPhone), new Date(), text(d.name), text(d.grade), text(d.term), text(d.parentPhone), text(d.payRef), false, salt, hash(d.pass, salt), text(d.plan)]);
    return { ok: true };
  }
  if (d.action === "login") {
    const b = blocked("s" + d.phone), r = students[find(d.phone)];
    if (b.yes || !r || hash(d.pass, r[8]) !== r[9]) { b.fail(); return { ok: false }; }
    return mine(r);
  }
  // من هنا للمستر بس
  const b = blocked("admin"), pass = ADMIN_PASSWORD;
  if (b.yes || !pass || d.password !== pass) { b.fail(); return { ok: false }; }
  const i = find(d.phone);
  if (d.action === "paid" && i >= 0) tab("students").getRange(i + 1, 8).setValue(d.paid === true);
  if (d.action === "reset" && i >= 0 && String(d.pass).length >= 6) {
    const salt = Utilities.getUuid();
    tab("students").getRange(i + 1, 9, 1, 2).setValues([[salt, hash(d.pass, salt)]]);
  }
  if (d.action === "price") {
    const j = rows("prices").findIndex(r => r[0] === d.grade);
    if (j >= 0) tab("prices").getRange(j + 1, 2).setValue(text(d.price));
    else tab("prices").appendRow([d.grade, text(d.price)]);
  }
  if (d.action === "addVideo") tab("videos").appendRow([Utilities.getUuid(), text(d.grade), text(d.term), text(d.title), text(d.url)]);
  if (d.action === "delVideo") {
    const j = rows("videos").findIndex(r => r[0] === d.id);
    if (j >= 0) tab("videos").deleteRow(j + 1);
  }
  return { ok: true, students: rows("students").map(info), prices: prices(), videos: videos() };
}