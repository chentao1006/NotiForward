"""Generate static localized landing pages from the committed homepage template."""
from argparse import ArgumentParser
from html import escape
from html.parser import HTMLParser
from pathlib import Path
import json,re
import blog

ROOT=Path(__file__).resolve().parent.parent
TEMPLATE=(ROOT/'_website/homepage.template.html').read_text()
HOST=(ROOT/'CNAME').read_text().strip()
FLUX=HOST.startswith('flux.')
LANGS={'en': ('en','English','/en/'), 'zh': ('zh-Hans','简体中文','/zh-hans/')}
LANGS.update({l:(tag,label,'/'+l+'/') for l,tag,label in [
    ('zh-hant','zh-Hant','繁體中文'),('ja','ja','日本語'),('ko','ko','한국어'),
    ('de','de','Deutsch'),('es','es','Español'),('fr','fr','Français'),('it','it','Italiano'),
]})
if not FLUX: LANGS['pt-br']=('pt-BR','Português (Brasil)','/pt-br/')
LABELS=dict(en='Language',zh='语言',ja='言語',ko='언어',de='Sprache',es='Idioma',fr='Langue',it='Lingua',
            **{'zh-hant':'語言','pt-br':'Idioma'})
DEFAULT='en' if FLUX else 'zh'
BASE='https://'+HOST

# Concise localized share copy, separate from search titles and descriptions.
SHARE_COPY={'en': ('NotiForward – Forward Mac notifications', 'Send selected Mac notifications to your phone and other devices with Bark, Telegram, ntfy and more.'), 'zh': ('知会 - Mac 通知转发', '免费把选定的 Mac 通知发送到手机等设备，支持 Bark、Telegram、ntfy 等服务及应用、关键词筛选。'), 'zh-hant': ('知會 - Mac 通知轉送', '免費將選定的 Mac 通知轉送到手機等裝置，支援 Bark、Telegram、ntfy 等服務及 App、關鍵字篩選。'), 'ja': ('NotiForward – Mac の通知を転送', '選んだ Mac の通知をスマートフォンなどへ転送。Bark、Telegram、ntfy などに対応し、アプリやキーワードで絞り込めます。'), 'ko': ('NotiForward – Mac 알림 전달', '선택한 Mac 알림을 휴대전화 등으로 전달합니다. Bark, Telegram, ntfy 등과 앱·키워드 필터를 지원합니다.'), 'de': ('NotiForward – Mac-Mitteilungen weiterleiten', 'Ausgewählte Mac-Mitteilungen an andere Geräte senden, mit Bark, Telegram, ntfy und mehr. Nach App und Stichwort filtern.'), 'fr': ('NotiForward – Transférer les notifications Mac', 'Recevez les notifications Mac sélectionnées sur votre mobile avec Bark, Telegram, ntfy et plus. Filtrez par app et mot-clé.'), 'es': ('NotiForward – Reenvía avisos del Mac', 'Envía notificaciones seleccionadas del Mac al móvil con Bark, Telegram, ntfy y más. Filtra por app y palabra clave.'), 'it': ('NotiForward – Inoltra le notifiche del Mac', 'Ricevi notifiche Mac selezionate sul telefono con Bark, Telegram, ntfy e altri servizi. Filtra per app e parola chiave.'), 'pt-br': ('NotiForward – Encaminhe notificações do Mac', 'Envie notificações escolhidas do Mac para o celular com Bark, Telegram, ntfy e outros serviços. Filtre por app e palavra-chave.')}
SHARE_ALT={'en': '{brand} app icon', 'zh': '{brand} 应用图标', 'zh-hant': '{brand} App 圖示', 'ja': '{brand} のアプリアイコン', 'ko': '{brand} 앱 아이콘', 'de': '{brand} App-Symbol', 'es': 'Icono de la app {brand}', 'fr': 'Icône de l’application {brand}', 'it': 'Icona dell’app {brand}', 'pt-br': 'Ícone do app {brand}'}
SHARE_BRAND=('NotiForward', '知会', '知會')

def share_icon_alt(loc):
    brand=SHARE_BRAND[1 if loc=="zh" else 2 if loc=="zh-hant" else 0]
    return SHARE_ALT[loc].format(brand=brand)


def canonical_path(loc):
    return '/' if loc==DEFAULT else LANGS[loc][2]
def guides_path(loc):
    return '/guides/'+('zh-hans' if loc=='zh' else loc)+'/'

def menu(loc,cls):
    items=''.join(f'<li><a href="{v[2]}" hreflang="{v[0]}" lang="{v[0]}" data-homepage-language="{l}"'
                  +(' aria-current="true"' if l==loc else '')+f'>{v[1]}</a></li>' for l,v in LANGS.items())
    return (f'<details class="site-language"><summary class="{cls}" aria-label="{LABELS[loc]}: {LANGS[loc][1]}">'
            f'<svg class="language-globe" aria-hidden="true" focusable="false" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><ellipse cx="12" cy="12" rx="4" ry="9"/><path d="M3 12h18"/></svg> {LANGS[loc][1]}</summary><ul>{items}</ul></details>')

VOID=set('area base br col embed hr img input link meta param source track wbr'.split())

class Parsed(HTMLParser):
    def __init__(self,s):
        super().__init__(convert_charrefs=False)
        self.s=s
        self.lines=[0]+[m.end() for m in re.finditer('\n',s)]
        self.open=[]
        self.tags=[]
        self.feed(s)
    def off(self):
        l,c=self.getpos()
        return self.lines[l-1]+c
    def handle_starttag(self,t,a):
        start=self.off(); end=start+len(self.get_starttag_text())
        row=[t,dict(a),start,end,end,end]
        self.tags.append(row)
        if t not in VOID:self.open.append(row)
    handle_startendtag=handle_starttag
    def handle_endtag(self,t):
        for i in range(len(self.open)-1,-1,-1):
            if self.open[i][0]==t:
                start=self.off()
                self.open[i][4:]=[start,self.s.index('>',start)+1]
                del self.open[i:]
                return

def edit(s, edits):
    last=len(s)
    for a,b,v in sorted(edits,reverse=True):
        assert b<=last,(a,b,last)
        s=s[:a]+v+s[b:];last=a
    return s

def normalize(s):
    edits=[]
    for t,a,x,y,_,_ in Parsed(s).tags:
        html=s[x:y]
        new=re.sub(r'((?:href|src)=")(?!(?:[\w-]+:|[\/#?]))([^"]+)"',r'\1/\2"',html)
        if new!=html: edits.append((x,y,new))
    return edit(s,edits)

def flux_page(locale):
    edits=[]
    base=locale if locale in {'en','zh'} else 'en'
    for t,a,x,y,_,z in Parsed(TEMPLATE).tags:
        if t=='button' and a.get('class')=='lang-toggle':
            edits.append((x,z,menu(locale,'lang-toggle')))
            continue
        if 'lang-en' not in a and 'lang-zh' not in a: continue
        # Nested old labels in the replaced button are handled with the whole button above.
        if any(start<=x<stop for start,stop,_ in edits):continue
        if 'lang-'+base not in a: edits.append((x,z,''))
        else:
            html=re.sub(r'\s+lang-(?:en|zh)(?=\s|>)','',TEMPLATE[x:y])
            edits.append((x,y,html))
    s=edit(TEMPLATE,edits)
    s=re.sub(r'\n\s*function toggleLang\(\).*?\n\s*}\n','\n',s,count=1,flags=re.S)
    s=re.sub(r'\n\s*const savedLang = .*?(?=        // Carousel Logic)','\n',s,count=1,flags=re.S)
    s=re.sub(r'\n\s*(?:\.zh-active )?\[lang-(?:en|zh)\]\s*\{[^{}]*\}','',s)
    # Localize metadata using the existing localized homepage headline and lead.
    title={'en':'Flux Monitor - Mac Monitoring & Remote Control','zh':'浮光面板 - Mac 监控与远程管理'}[base]
    description={'en':'Flux Monitor is a Mac monitoring, management, and remote control dashboard with a native macOS launcher and Flux Remote mobile client.','zh':'浮光面板由 Mac 启动器、网页控制面板和浮光远控组成，支持系统监控、端口管理、日志、Docker 和 Nginx。'}[base]
    return flux_translate(s,locale) if locale!=base else (s,title,description)

def flux_translate(s,loc):
    src=(ROOT/'_website/flux-'+Path(loc)) if False else ROOT/'_website'/('flux-'+loc+'.txt')
    lines=src.read_text().splitlines()
    assert len(lines)==len(FLUX_FIELDS)+2, (loc,len(lines),len(FLUX_FIELDS)+2)
    mapped=dict(zip(FLUX_FIELDS,lines[2:]))
    matches=[r for r in Parsed(s).tags if r[3]<r[4] and r[0] in ('span','p','h2','h3','li','a')
             and '<' not in s[r[3]:r[4]] and r[2]>s.index('<body') and not r[1].get('data-homepage-language')
             and 'aria-hidden' not in r[1]]
    edits=[]
    for t,a,x,y,z,w in matches:
        original=' '.join(s[y:z].split())
        if original in mapped:
            edits.append((y,z,escape(mapped[original])))
            if a.get('href')=='/guides/en/':
                edits.append((x,y,s[x:y].replace('/guides/en/',guides_path(loc))))
    assert set(mapped) <= {' '.join(s[r[3]:r[4]].split()) for r in matches},loc
    return edit(s,edits),lines[0],lines[1]

FLUX_FIELDS=(ROOT/'_website/flux-fields.txt').read_text().splitlines() if FLUX else []

def noti_page(locale):
    scripts=[row for row in Parsed(TEMPLATE).tags if row[0]=='script' and 'const i18n =' in TEMPLATE[row[3]:row[4]]]
    assert len(scripts)==1
    script=scripts[0]
    base=locale if locale in {'en','zh'} else 'en'
    table=re.search(r'(?ms)^\s{12}'+base+r': \{\n(.*?)^\s{12}\}',TEMPLATE[script[3]:script[4]])[1]
    data={k:json.loads(v) for k,v in re.findall(r'(\w+): ("(?:\\.|[^"\\])*")',table)}
    if locale!=base:
        localized=json.loads((ROOT/'_website'/('noti-'+locale+'.json')).read_text())
        assert not (data.keys()-localized.keys()-{'app_store_badge','app_name'}), (locale,data.keys()-localized.keys())
        data.update(localized)
    edits=[(script[2],script[5],'')]
    for t,a,x,y,z,w in Parsed(TEMPLATE).tags:
        if t=='button' and a.get('id')=='lang-toggle':
            edits.append((x,w,menu(locale,'btn-lang')))
        elif a.get('data-i18n'):
            key=a['data-i18n']; html=re.sub(r'\s+data-i18n="[^"]+"','',TEMPLATE[x:y])
            if key=='nav_guides':
                html=html.replace('/guides/zh-hans/',guides_path(locale))
            edits.extend([(x,y,html),(y,z,data[key])])
        elif 'data-shot' in a:
            folder=LANGS[locale][0]
            src=f'/AppStore/captures/v1.4.6/{folder}/{a["data-shot"]}.png'
            html=re.sub(r'\s+data-(?:shot|alt)="[^"]+"','',TEMPLATE[x:y])
            html=re.sub(r'src="[^"]+"',f'src="{src}"',html)
            html=html.replace('alt=""',f'alt="{escape(data[a["data-alt"]],quote=True)}"')
            edits.append((x,y,html))
        elif 'data-app-store-badge' in a:
            edits.append((x,y, f'<img src="{data["app_store_badge"]}" alt="{escape(data["app_store_alt"],quote=True)}">'))
    s=edit(TEMPLATE,edits)
    cards=[]
    for slug in ('mac-notifications-to-iphone','filter-mac-notifications'):
        href=guides_path(locale)+slug+'/'
        guide=(ROOT/href.strip('/')/'index.html').read_text()
        title=re.search(r'<h1>(.*?)</h1>',guide,re.S)[1]
        description=next(a['content'] for tag,a,*_ in Parsed(guide).tags if tag=='meta' and a.get('name')=='description')
        cards.append(f'<a href="{href}"><strong>{title}</strong><span>{escape(description)}</span><b aria-hidden="true">→</b></a>')
    blog_label=escape(blog.posts(ROOT)[0]['translations'][locale]['blog'])
    blog_link=f'<a href="{blog.path(locale)}" class="blog-nav">{blog_label}</a>'
    s=re.sub(r'(<a href="[^"]+" class="guides-nav">.*?</a>)', lambda match: match[1]+blog_link,s,count=1)
    s=s.replace('<div class="footer-links">','<div class="footer-links">'+blog_link,1)
    s=s.replace('<!-- GUIDE-CARDS -->','<div class="guide-home-grid">'+''.join(cards)+'</div>')
    s=s.replace('</head>','<style>.nav-links > .btn-lang { display: inline-flex !important; white-space: nowrap; }</style>\n</head>',1)
    return s,data['page_title'],data['hero_subtitle']

def render(loc,path):
    s,t,d=(flux_page if FLUX else noti_page)(loc)
    s=re.sub(r'(<html\s+lang=")[^"]+(")',rf'\g<1>{LANGS[loc][0]}\2',s,count=1)
    s=re.sub(r'<title>.*?</title>','<title>'+escape(t)+'</title>',s,count=1,flags=re.S)
    s=re.sub(r'<meta name="description"\s+content="[^"]*">',f'<meta name="description" content="{escape(d,quote=True)}">',s,count=1)
    canonical=f'    <link rel="canonical" href="{BASE+canonical_path(loc)}">\n'
    alternates=[(v[0],canonical_path(l)) for l,v in LANGS.items()]+[('x-default','/')]
    canonical+=''.join(f'    <link rel="alternate" hreflang="{l}" href="{BASE+p}">\n' for l,p in alternates)
    if not FLUX:
        url=BASE+canonical_path(loc)
        image=BASE+'/assets/share-app-icon.png'
        screenshot=BASE+'/AppStore/captures/v1.4.6/'+LANGS[loc][0]+'/01.png'
        share_title,share_description=SHARE_COPY[loc]
        alt=share_icon_alt(loc)
        meta={
            'og:type':'website','og:site_name':'NotiForward','og:title':share_title,'og:description':share_description,
            'og:url':url,'og:image':image,'og:image:secure_url':image,'og:image:type':'image/png','og:image:width':'512','og:image:height':'512','og:image:alt':alt,
            'og:locale':{'en':'en_US','zh':'zh_CN','zh-hant':'zh_TW','de':'de_DE','es':'es_ES','fr':'fr_FR','it':'it_IT','ja':'ja_JP','ko':'ko_KR','pt-br':'pt_BR'}[loc]
        }
        canonical+=''.join(f'    <meta property="{k}" content="{escape(v,quote=True)}">\n' for k,v in meta.items())
        for k,v in {'twitter:card':'summary','twitter:title':share_title,'twitter:description':share_description,'twitter:image':image,'twitter:image:alt':alt}.items():
            canonical+=f'    <meta name="{k}" content="{escape(v,quote=True)}">\n'
        canonical+=f'    <link rel="image_src" href="{image}">\n'
        structured={
            '@context':'https://schema.org','@type':'SoftwareApplication','name':'NotiForward',
            'alternateName':'知会','description':d,'url':url,'inLanguage':LANGS[loc][0],
            'operatingSystem':'macOS 12 or later','applicationCategory':'UtilitiesApplication',
            'image':image,'screenshot':screenshot,
            'downloadUrl':'https://apps.apple.com/app/id6826877013',
            'offers':{'@type':'Offer','price':0,'priceCurrency':'USD'}
        }
        canonical+='    <script type="application/ld+json">'+json.dumps(structured,ensure_ascii=False).replace('<','\\u003c')+'</script>\n'
    s=s.replace('</head>',canonical+'</head>',1)
    s=s.replace('</head>', '<link rel="stylesheet" href="/language-menu.css?v=20261231"><script src="/language-menu.js?v=20261231" defer></script>\n</head>', 1)
    locale_script=(ROOT/'_website/homepage-language.js').read_text()
    s=s.replace('</head>', '<style>'+ (ROOT/'_website/homepage-language.css').read_text()+'</style>\n</head>',1)
    locale_script=locale_script.replace('__PATHS__',json.dumps({l:v[2] for l,v in LANGS.items()})).replace('__DEFAULT__',DEFAULT).replace('__STORAGE_KEY__','flux-lang' if FLUX else 'notiforward-manual-language-v2')
    s=s.replace('</head>', '<script id="homepage-language">\n'+locale_script+'</script>\n</head>',1)
    s=re.sub(r'<p><a href="/guides/[^"]+">[^<]*</a>[^\n]*</p>', '', s)
    return '\n'.join(l.rstrip() for l in normalize(s).splitlines()).rstrip()+'\n'

def blog_downloads(locale):
    # Use the same localized badges and store URLs as the homepage hero.
    source=noti_page(locale)[0]
    hero=re.search(r'<div class="hero-btns">(.+?)</div>',source,re.S)[1]
    badges=re.findall(r'<a\b[^>]*class="[^"]*app-store-badge[^"]*"[^>]*>.*?</a>',hero,re.S)
    assert badges, locale
    return normalize(''.join(badges))

def blog_nav(locale, slug, supported):
    source=noti_page(locale)[0]
    nav=re.search(r'<nav class="navbar">.*?</nav>',source,re.S)[0]
    nav=re.sub(r'href="#([^"]*)"', lambda m:'href="'+canonical_path(locale)+(('#'+m[1]) if m[1] else '')+'"',nav)
    for loc,(_,_,home) in LANGS.items():
        if loc in supported:
            nav=nav.replace(f'href="{home}" hreflang=',f'href="{blog.path(loc,slug)}" hreflang=')
        else:
            nav=re.sub(r'<li><a href="'+re.escape(home)+r'" hreflang=.*?</li>','',nav)
    nav=re.sub(r' data-homepage-language="[^"]+"','',nav)
    nav=nav.replace('class="blog-nav"','class="blog-nav" aria-current="page"')
    return normalize(nav)

def sitemap():
    f=ROOT/'sitemap.xml'
    txt=f.read_text()
    for locale in LANGS:
        if locale==DEFAULT: continue
        path=canonical_path(locale)
        row=f'  <url><loc>{BASE+path}</loc></url>\n'
        if row not in txt:
            target=f'  <url><loc>{BASE}/</loc></url>\n'
            assert target in txt
            txt=txt.replace(target,target+row,1)
    new_lists={BASE+blog.path(l) for p in blog.posts(ROOT) for l in p['translations']
               if f'<loc>{BASE+blog.path(l,p["slug"])}</loc>' not in txt}
    for target in blog.page_files(ROOT,BASE,LANGS,canonical_path,guides_path,blog_downloads,blog_nav):
        url=BASE+'/'+str(target.relative_to(ROOT).parent)+'/'
        loc=f'<loc>{url}</loc>'
        # Article publication dates and the newest visible article on each list
        # provide deterministic lastmod dates; never touch unrelated site URLs.
        dates=[p['date'] for p in blog.posts(ROOT) for l in p['translations']
               if url in (BASE+blog.path(l,p['slug']),BASE+blog.path(l))]
        row=f'  <url>{loc}<lastmod>{max(dates)}</lastmod></url>\n'
        match=re.search(r'  <url>'+re.escape(loc)+r'(?:<lastmod>[^<]+</lastmod>)?</url>\n',txt)
        if match:
            # Preserve old entries that do not have dates unless a new article
            # has actually changed this list (or the entry is itself new).
            if '<lastmod>' in match.group() or url in new_lists:
                txt=txt[:match.start()]+row+txt[match.end():]
        else:
            txt=txt.replace('</urlset>',row+'</urlset>',1)
    return txt

def main():
    parser=ArgumentParser(); parser.add_argument('--check',action='store_true'); args=parser.parse_args()
    files={ROOT/'index.html':render(DEFAULT,'/'),ROOT/'sitemap.xml':sitemap()}
    for loc,(_,_,p) in LANGS.items():
        files[ROOT/p.lstrip('/')/'index.html']=render(loc,p)
    files.update(blog.page_files(ROOT,BASE,LANGS,canonical_path,guides_path,blog_downloads,blog_nav))
    files[ROOT/'blog/index.html']=files[ROOT/blog.path(DEFAULT).strip('/')/'index.html']
    for f,s in files.items():
        if args.check:
            if not f.is_file() or f.read_text()!=s: raise SystemExit(f'Stale generated file: {f.relative_to(ROOT)}')
        else:
            f.parent.mkdir(parents=True,exist_ok=True); f.write_text(s)
    print(f'{HOST}: generated pages are synchronized')
if __name__=='__main__':main()
