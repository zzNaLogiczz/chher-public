/// 网页导出的样式和脚本,照设计稿 export-sample.html。
library;

const museumWebCss = r'''
:root{--bg:#F4F6F9;--sheet:#fff;--well:rgba(24,38,64,.045);--text:#1C2024;--text2:#5F636B;--text3:#A0A3AB;--accent:#0D74CE;--green:#2B9A66;--amber:#A35F00;--hit:rgba(13,116,206,.16);--hitc:rgba(13,116,206,.32);--ring:0 0 0 .5px rgba(24,38,64,.10);--sh:0 0 0 .5px rgba(24,38,64,.08),0 1px 1px rgba(24,38,64,.035),0 16px 32px -20px rgba(24,38,64,.18)}
html.dark{--bg:#0B0B0C;--sheet:#17181B;--well:rgba(0,0,0,.35);--text:#EDEEF0;--text2:#A1A4AB;--text3:#6E7179;--accent:#70B8FF;--green:#4CC38A;--amber:#FFCA16;--hit:rgba(112,184,255,.2);--hitc:rgba(112,184,255,.38);--ring:0 0 0 .5px rgba(255,255,255,.08);--sh:inset 0 1px 0 rgba(255,255,255,.06),0 0 0 .5px rgba(255,255,255,.05)}
@media (prefers-color-scheme:dark){html:not(.light){--bg:#0B0B0C;--sheet:#17181B;--well:rgba(0,0,0,.35);--text:#EDEEF0;--text2:#A1A4AB;--text3:#6E7179;--accent:#70B8FF;--green:#4CC38A;--amber:#FFCA16;--hit:rgba(112,184,255,.2);--hitc:rgba(112,184,255,.38);--ring:0 0 0 .5px rgba(255,255,255,.08);--sh:inset 0 1px 0 rgba(255,255,255,.06),0 0 0 .5px rgba(255,255,255,.05)}}
*{box-sizing:border-box}
html{scroll-padding-top:76px}
body{margin:0;background:var(--bg);color:var(--text);font:16px/1.8 -apple-system,BlinkMacSystemFont,"PingFang SC","Noto Sans CJK SC","Microsoft YaHei",sans-serif;-webkit-font-smoothing:antialiased}
a{color:inherit;text-decoration:none}
.top{position:sticky;top:0;z-index:5;height:60px;display:flex;align-items:center;gap:16px;padding:0 24px;background:color-mix(in srgb,var(--bg) 92%,transparent);backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px)}
.brand{font-size:13px;color:var(--text3);white-space:nowrap}
.brand b{color:var(--text2);font-weight:600}
.find{margin-left:auto;display:flex;align-items:center;gap:6px;height:38px;width:min(380px,100%);border-radius:19px;background:var(--well);box-shadow:inset 0 1px 2px rgba(24,38,64,.08);padding:0 6px 0 14px}
.find input{flex:1;min-width:0;border:0;background:none;outline:none;font:inherit;font-size:15px;color:var(--text)}
.find input::placeholder{color:var(--text3)}
.find .n{font-size:13px;color:var(--text3);font-variant-numeric:tabular-nums;white-space:nowrap}
.find button{width:30px;height:30px;border:0;border-radius:50%;background:none;color:var(--text2);font-size:15px;cursor:pointer}
.find button:hover{background:var(--well)}
.tocbtn{display:none;border:0;background:none;font:inherit;font-size:14px;color:var(--text2);cursor:pointer;padding:6px 4px}
.wrap{display:grid;grid-template-columns:232px minmax(0,700px);gap:40px;justify-content:center;padding:12px 24px 80px}
.toc{position:sticky;top:76px;align-self:start;font-size:14px;line-height:1.6;max-height:calc(100vh - 96px);overflow:auto}
.toc .lb{font-size:12px;color:var(--text3);font-weight:600;margin:18px 0 6px}
.toc .lb:first-child{margin-top:4px}
.toc a{display:block;padding:5px 10px;border-radius:10px;color:var(--text2)}
.toc a.sub{padding-left:22px;font-size:13.5px}
.toc a:hover{background:var(--well)}
.toc a.on{background:var(--sheet);color:var(--text);font-weight:600;box-shadow:var(--sh)}
.toc .meta{font-size:12px;color:var(--text3);margin-top:22px;line-height:1.7;padding:0 10px}
.crumb{font-size:14px;font-weight:600;color:var(--accent);margin-top:18px}
h1{font-size:28px;line-height:1.38;letter-spacing:-.3px;margin:6px 0 0}
.label{margin-top:18px;padding:14px 18px;border-radius:14px;background:var(--well);box-shadow:inset 0 1px 2px rgba(24,38,64,.07);display:grid;grid-template-columns:auto 1fr;gap:4px 16px;font-size:13.5px;line-height:1.65}
.label .no{grid-column:1/3;font-size:13px;font-weight:600;color:var(--text3);letter-spacing:.06em;font-variant-numeric:tabular-nums;margin-bottom:4px}
.label dt{color:var(--text3)}.label dd{margin:0;color:var(--text2);word-break:break-all}
.label dd a{color:var(--accent)}
.au{display:flex;align-items:center;gap:12px;margin-top:28px}
.au img{width:40px;height:40px;border-radius:50%;box-shadow:var(--ring);object-fit:cover}
.au .nm{font-size:16px;font-weight:600}
.au .l2{font-size:13px;color:var(--text3);display:flex;gap:6px;align-items:center;flex-wrap:wrap}
.lv{display:inline-flex;align-items:center;height:18px;padding:0 6px;border-radius:5px;font-size:12px;font-weight:600;color:#3B5574;background:rgba(59,85,116,.1)}
html.dark .lv{color:#B3C5DD;background:rgba(179,197,221,.12)}
.op{color:var(--accent);font-weight:600;font-size:12px}
article p{margin:14px 0}
article p.h{font-weight:600;font-size:17px;margin-top:26px}
article .lk{color:var(--accent)}
article mark.y{background:#FFE770;color:#1C2024;padding:0 2px;border-radius:2px}
article figure{margin:18px 0}
article img{display:block;width:100%;border-radius:12px;box-shadow:var(--ring);cursor:zoom-in}
html.dark article img{filter:brightness(.92)}
.well{margin-top:22px;padding:12px 16px;border-radius:14px;background:var(--well);box-shadow:inset 0 1px 2px rgba(24,38,64,.07);font-size:14px}
.well .hd{display:flex;gap:8px;align-items:baseline;color:var(--text3);font-size:13px;margin-bottom:4px}
.well .hd b{color:var(--green);font-weight:600;font-size:14px}
.rr{display:grid;grid-template-columns:64px 40px 1fr;gap:8px;line-height:2}
.rr .v{color:var(--green);font-weight:600;font-variant-numeric:tabular-nums}
.rr .w{color:var(--text2)}
.ne{padding:6px 0}
.ne .n1{font-size:13px;color:var(--text2);font-weight:600}
.ne .n1 small{font-weight:400;color:var(--text3);margin-left:8px}
.ne .tx{font-size:15px}
.to{color:var(--text3)}
.ch{display:flex;align-items:baseline;gap:8px;margin:44px 0 6px}
.ch b{font-size:20px}.ch small{font-size:15px;color:var(--text3)}
.cm{display:grid;grid-template-columns:32px 1fr;gap:12px;padding:14px 0}
.cm img{width:32px;height:32px;border-radius:50%;box-shadow:var(--ring)}
.cm .n1{display:flex;gap:8px;align-items:baseline;font-size:13px;color:var(--text3);white-space:nowrap}
.cm .n1 b{font-size:15px;color:var(--text);font-weight:600}
.cm .n1 .fl{margin-left:auto;font-variant-numeric:tabular-nums}
.cm .tx{font-size:16px;margin-top:2px}
.kids{margin-top:4px}
.kids .cm{grid-template-columns:24px 1fr;gap:8px;padding:10px 0}
.kids .cm img{width:24px;height:24px}
mark.hit{background:var(--hit);color:inherit;border-radius:4px;padding:0 1px}
mark.hit.cur{background:var(--hitc);box-shadow:0 0 0 1.5px color-mix(in srgb,var(--accent) 50%,transparent)}
footer{margin-top:56px;padding-top:18px;font-size:12.5px;color:var(--text3);line-height:1.8;box-shadow:inset 0 .5px 0 rgba(24,38,64,.12)}
.lbx{position:fixed;inset:0;z-index:20;background:rgba(0,0,0,.86);display:none;place-items:center;cursor:zoom-out}
.lbx.on{display:grid}
.lbx img{max-width:92vw;max-height:88vh;border-radius:6px}
@media (max-width:760px){
 .wrap{grid-template-columns:1fr;padding:4px 18px 60px;gap:0}
 .toc{display:none;position:fixed;top:60px;left:0;right:0;max-height:none;bottom:auto;z-index:6;background:var(--sheet);padding:10px 14px 18px;box-shadow:0 20px 40px -20px rgba(0,0,0,.4);border-radius:0 0 20px 20px}
 body.tocon .toc{display:block}
 .tocbtn{display:block}
 .top{padding:0 14px;gap:8px}
 .brand{display:none}
 .find{width:auto;flex:1}
 h1{font-size:23px}
 body{font-size:16px}
}
blockquote{margin:12px 0;padding:8px 14px;border-radius:12px;background:var(--well);color:var(--text2);font-size:14px}
blockquote cite{display:block;font-style:normal;font-size:12px;color:var(--text3)}
blockquote img{max-width:240px}
img.sm{display:inline;width:auto;height:1.3em;vertical-align:-.25em;box-shadow:none;border-radius:0;cursor:auto}
.card{display:block;margin:12px 0;padding:10px 14px;border-radius:12px;box-shadow:var(--sh);background:var(--sheet);color:var(--accent);word-break:break-all}
.warn{color:var(--amber);font-size:13px}.miss{color:var(--text3);font-size:13px}
.list a{display:block;padding:12px 16px;margin:10px 0;border-radius:14px;background:var(--sheet);box-shadow:var(--sh)}
.list small{display:block;color:var(--text3);font-size:13px}
.solo{max-width:700px;margin:0 auto;padding:24px 18px 60px}
''';

const museumWebScript = r'''
(function(){
var main=document.getElementById('main'),q=document.getElementById('q'),n=document.getElementById('n'),hits=[],cur=-1,t;
function norm(s){return s.replace(/[\uff01-\uff5e]/g,function(c){return String.fromCharCode(c.charCodeAt(0)-0xfee0)}).toLowerCase()}
function clear(){main.querySelectorAll('mark.hit').forEach(function(m){m.replaceWith(document.createTextNode(m.textContent))});main.normalize();hits=[];cur=-1}
function run(){clear();var w=norm(q.value.trim());if(!w){n.textContent='';return}
 var tw=document.createTreeWalker(main,NodeFilter.SHOW_TEXT,null),nodes=[],x;while(x=tw.nextNode())nodes.push(x);
 nodes.forEach(function(node){var s=node.nodeValue,ns=norm(s),i=ns.indexOf(w);if(i<0)return;var frag=document.createDocumentFragment(),last=0;
  while(i>=0){frag.appendChild(document.createTextNode(s.slice(last,i)));var m=document.createElement('mark');m.className='hit';m.textContent=s.slice(i,i+w.length);frag.appendChild(m);hits.push(m);last=i+w.length;i=ns.indexOf(w,last)}
  frag.appendChild(document.createTextNode(s.slice(last)));node.replaceWith(frag)});
 if(hits.length){go(0)}else n.textContent='没有找到'}
function go(i){if(!hits.length)return;if(cur>=0)hits[cur].classList.remove('cur');cur=(i+hits.length)%hits.length;hits[cur].classList.add('cur');n.textContent=(cur+1)+' / '+hits.length;hits[cur].scrollIntoView({block:'center',behavior:'smooth'})}
q.addEventListener('input',function(){clearTimeout(t);t=setTimeout(run,150)});
q.addEventListener('keydown',function(e){if(e.key==='Enter'){e.preventDefault();go(e.shiftKey?cur-1:cur+1)}});
document.getElementById('nx').onclick=function(){go(cur+1)};document.getElementById('pv').onclick=function(){go(cur-1)};
var lb=document.getElementById('lbx');main.addEventListener('click',function(e){if(e.target.tagName==='IMG'&&e.target.closest('figure')){lb.querySelector('img').src=e.target.src;lb.classList.add('on')}});lb.onclick=function(){lb.classList.remove('on')};
document.getElementById('tb').onclick=function(){document.body.classList.toggle('tocon')};
var links=[].slice.call(document.querySelectorAll('.toc a'));links.forEach(function(a){a.addEventListener('click',function(){document.body.classList.remove('tocon')})});
var secs=links.map(function(a){return document.querySelector(a.getAttribute('href'))});
function spy(){var y=window.scrollY+100,on=0;secs.forEach(function(s,i){if(s&&s.getBoundingClientRect().top+window.scrollY<=y)on=i});links.forEach(function(a,i){a.classList.toggle('on',i===on)})}
addEventListener('scroll',spy,{passive:true});spy();
})();
''';
