// Rebuilds Punch/www/index.html from the shared source. Run: node build-www.js
const fs=require("fs"),p=require("path");
let s=fs.readFileSync(p.join(__dirname,"../punch-src/timecard.html"),"utf8");
const swap=(a,b)=>{ if(s.split(a).length!==2) throw new Error("expected exactly one: "+a); s=s.replace(a,()=>b); };
swap("rate:null, otEnabled","rate:25, otEnabled");
swap("נפתח מסך האבטחה של אנדרואיד","נפתחות ההגדרות של האייפון");
const head='<!doctype html><html lang="he" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><style>html{color-scheme:light dark}body{margin:0;font:14px system-ui}img{max-width:100%}[hidden]{display:none!important}</style></head><body>';
fs.writeFileSync(p.join(__dirname,"Punch/www/index.html"),head+s+"</body></html>");
console.log("www rebuilt");
