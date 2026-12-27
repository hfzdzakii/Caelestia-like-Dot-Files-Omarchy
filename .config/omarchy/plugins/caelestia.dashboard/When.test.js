// Run: node When.test.js
const fs = require("fs")
const src = fs.readFileSync(__dirname + "/When.js", "utf8").replace(".pragma library", "")
const parse = new Function(src + "; return parse")()
const now = new Date(2026, 11, 27, 10, 30) // Sunday 27 Dec 2026, 10:30
const pad = n => String(n).padStart(2, "0")
const show = r => r ? `${pad(r.at.getDate())}/${pad(r.at.getMonth() + 1)}/${r.at.getFullYear()} ${r.hasTime ? pad(r.at.getHours()) + ":" + pad(r.at.getMinutes()) : "-"}` : "null"
const cases = {
  "beli susu": "null",
  "beli 2 telur dan 3 roti": "null",
  "sun cream": "null",
  "maybe call mark": "null",
  "read chapter 12": "null",
  "bayar kos jumat jam 9": "01/01/2027 09:00",
  "bayar kos jum'at jam 9 malam": "01/01/2027 21:00",
  "besok jam 9": "28/12/2026 09:00",
  "besok pagi": "28/12/2026 08:00",
  "lusa sore": "29/12/2026 16:00",
  "rapat senin depan jam 14.00": "28/12/2026 14:00",
  "rapat jumat depan": "01/01/2027 -",
  "ketemu minggu depan": "03/01/2027 -",
  "hari minggu jam 7 malam": "27/12/2026 19:00",
  "hari minggu jam 8": "03/01/2027 08:00",
  "nonton malam minggu": "02/01/2027 19:00",
  "nonton jam 8 malam minggu": "27/12/2026 20:00",
  "nanti malam": "27/12/2026 19:00",
  "jam 9": "28/12/2026 09:00",
  "jam 2 siang": "27/12/2026 14:00",
  "jam 12 malam": "28/12/2026 00:00",
  "jam setengah 8 malam": "27/12/2026 19:30",
  "pukul 14:45 rapat": "27/12/2026 14:45",
  "5 menit lagi": "27/12/2026 10:35",
  "teh dalam 5 menit": "27/12/2026 10:35",
  "2 jam 30 menit lagi": "27/12/2026 13:00",
  "sejam lagi": "27/12/2026 11:30",
  "setengah jam lagi": "27/12/2026 11:00",
  "3 hari lagi jam 9": "30/12/2026 09:00",
  "seminggu lagi": "03/01/2027 -",
  "ulang tahun 5 januari": "05/01/2027 -",
  "servis motor tanggal 5 jam 10": "05/01/2027 10:00",
  "tgl 31": "31/12/2026 -",
  "kontrol 5/1 14.30": "05/01/2027 14:30",
  "deadline 2027-02-10": "10/02/2027 -",
  "salah 31/2": "null",
  "call mum 6pm": "27/12/2026 18:00",
  "dentist tomorrow 9:30": "28/12/2026 09:30",
  "report friday 10am": "01/01/2027 10:00",
  "tea in 5 min": "27/12/2026 10:35",
  "in an hour": "27/12/2026 11:30",
  "standup mon 9:00": "28/12/2026 09:00",
  "pay rent on friday": "01/01/2027 -",
  "party tonight at 8pm": "27/12/2026 20:00",
  "flight jan 5th at 6:15 am": "05/01/2027 06:15",
  "next week": "03/01/2027 -",
  "next month": "27/01/2027 -",
  "lunch at noon": "27/12/2026 12:00",
}
let failed = 0
for (const [text, want] of Object.entries(cases)) {
  const got = show(parse(text, now, null))
  if (got !== want) { failed++; console.log(`FAIL "${text}": got ${got}, want ${want}`) }
}
const picked = show(parse("dokter jam 9", now, new Date(2027, 0, 8)))
if (picked !== "08/01/2027 09:00") { failed++; console.log("FAIL base day:", picked) }
console.log(failed ? `${failed} failed` : `${Object.keys(cases).length + 1} passed`)
process.exit(failed ? 1 : 0)
