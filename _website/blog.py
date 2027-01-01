"""Static blog. Keep article translations together in blog-posts.json."""
from html import escape
import json
import re
from hashlib import sha256

# Search and share copy is distinct from the visible long abstracts.
INDEX_SEO = {
    'zh': ('博客 · Mac 通知转发与筛选', '知会官方博客：了解如何将重要的 Mac 通知转发到手机，通过应用和关键词筛选消息，减少不必要的干扰。', '知会应用图标', 'zh_CN'),
    'zh-hant': ('部落格 · Mac 通知轉送與篩選', '知會官方部落格：瞭解如何將重要的 Mac 通知轉送到手機，透過 App 與關鍵字篩選訊息，減少不必要的干擾。', '知會 App 圖示', 'zh_TW'),
    'en': ('Blog · Mac notification forwarding and filters', 'The NotiForward blog: learn how to forward important Mac notifications to your devices, select apps and filter messages with keywords.', 'NotiForward app icon', 'en_US'),
    'ja': ('ブログ · Mac の通知転送とフィルター', 'NotiForward 公式ブログ。重要な Mac の通知をスマートフォンなどへ転送し、アプリやキーワードで絞り込む方法を紹介します。', 'NotiForward のアプリアイコン', 'ja_JP'),
    'ko': ('블로그 · Mac 알림 전달 및 필터', 'NotiForward 공식 블로그. 중요한 Mac 알림을 다른 기기로 전달하고 앱과 키워드로 필요한 메시지만 선택하는 방법을 알아보세요.', 'NotiForward 앱 아이콘', 'ko_KR'),
    'de': ('Blog · Mac-Mitteilungen weiterleiten und filtern', 'Der NotiForward-Blog erklärt, wie Sie wichtige Mac-Mitteilungen an andere Geräte senden und sie nach Apps und Stichwörtern filtern.', 'NotiForward App-Symbol', 'de_DE'),
    'es': ('Blog · Reenvío y filtros de avisos del Mac', 'El blog de NotiForward explica cómo reenviar avisos importantes del Mac a otros dispositivos y filtrarlos por app y palabra clave.', 'Icono de NotiForward', 'es_ES'),
    'fr': ('Blog · Transfert et filtrage des notifications Mac', 'Le blog de NotiForward explique comment transférer les notifications Mac importantes vers d’autres appareils et les filtrer par app et mot-clé.', 'Icône de NotiForward', 'fr_FR'),
    'it': ('Blog · Inoltro e filtri delle notifiche Mac', 'Il blog di NotiForward spiega come inoltrare le notifiche Mac importanti ad altri dispositivi e filtrarle per app e parola chiave.', 'Icona di NotiForward', 'it_IT'),
    'pt-br': ('Blog · Encaminhamento e filtros de avisos do Mac', 'O blog do NotiForward explica como encaminhar notificações importantes do Mac para outros dispositivos e filtrá-las por app e palavra-chave.', 'Ícone do NotiForward', 'pt_BR'),
}

def posts(root):
    return json.loads((root/'_website/blog-posts.json').read_text())

def path(locale, slug=''):
    return '/blog/'+('zh-hans' if locale=='zh' else locale)+'/'+(slug+'/' if slug else '')

def page_files(root, base, langs, canon, guides, downloads, nav):
    items=posts(root)
    files={}
    # URLs include content versions so cached grid CSS cannot affect new HTML.
    blog_css='/blog/blog.css?v='+sha256((root/'blog/blog.css').read_bytes()).hexdigest()[:12]
    site_css='/index.css?v='+sha256((root/'index.css').read_bytes()).hexdigest()[:12]
    lang_css=(root/'_website/homepage-language.css').read_text()
    for locale, (tag,native,_) in langs.items():
        articles=[p for p in items if locale in p['translations']]
        assert articles, locale
        label=articles[0]['translations'][locale]['blog']
        for post in [None,*articles]:
            copy=(post or articles[0])['translations'][locale]
            slug=post['slug'] if post else ''
            target=path(locale,slug)
            url=base+target
            title=copy['title'] if post else INDEX_SEO[locale][0]
            description=copy['summary'] if post else INDEX_SEO[locale][1]
            g=(root/guides(locale).strip('/')/'index.html').read_text()
            supported=[l for l in langs if not post or l in post['translations']]
            header=nav(locale, slug, supported)
            brand='知会' if locale=='zh' else '知會' if locale=='zh-hant' else 'NotiForward'
            if post:
                content='<article class="post-body"><p class="post-kicker"><a href="'+path(locale)+'">'+escape(label)+'</a> · <time datetime="'+post['date']+'">'+post['date']+'</time></p><h1>'+escape(title)+'</h1><p class="post-lead">'+escape(description)+'</p>'
                content+=''.join('<h2>'+escape(t)+'</h2><p>'+escape(p)+'</p>' for t,p in copy['sections'])
                content+='<p class="post-next"><a href="'+guides(locale)+'filter-mac-notifications/">'+escape(copy['guide'])+' →</a></p>'
                content+='<aside class="post-download"><h2>'+escape(copy['download_title'])+'</h2><p>'+escape(copy['download_intro'])+'</p><div class="post-download-links">'+downloads(locale)+'</div></aside></article>'
            else:
                content='<h1>'+escape(label)+'</h1><div class="post-list">'+''.join('<a class="post-card" href="'+path(locale,p['slug'])+'"><div class="post-card-content" style="grid-column:1/-1;min-width:0;width:100%"><time datetime="'+p['date']+'">'+p['date']+'</time><h2>'+escape(p['translations'][locale]['title'])+'</h2><p class="post-abstract">'+escape(p['translations'][locale]['abstract'])+'</p></div></a>' for p in sorted(articles,key=lambda p:p['date'],reverse=True))+'</div>'
            supported=[l for l in langs if not post or l in post['translations']]
            alternates={langs[l][0]:base+path(l,slug) for l in supported}
            alternates['x-default']=base+path('en' if 'en' in supported else supported[0],slug)
            links='\n'.join(f'<link rel="alternate" hreflang="{l}" href="{u}">' for l,u in alternates.items())
            image=base+'/assets/share-app-icon.png'
            headline=title if post else label
            title=brand+' – '+title
            image_alt,OgLocale=INDEX_SEO[locale][2:]
            seo={
                'og:type':'article' if post else 'website','og:title':title,'og:description':description,
                'og:site_name':brand,'og:url':url,'og:image':image,'og:image:secure_url':image,
                'og:image:type':'image/png','og:image:width':'512','og:image:height':'512',
                'og:image:alt':image_alt,'og:locale':OgLocale,
            }
            if post:
                seo['article:published_time']=post['date']
                seo['article:section']=label
            metadata='\n'.join(f'<meta property="{k}" content="{escape(v,quote=True)}">' for k,v in seo.items())
            metadata+=''.join(f'\n<meta property="og:locale:alternate" content="{INDEX_SEO[l][3]}">' for l in supported if l!=locale)
            publisher={'@type':'Organization','name':brand,'url':base+canon(locale),'logo':{'@type':'ImageObject','url':image,'width':512,'height':512}}
            image_object={'@type':'ImageObject','url':image,'width':512,'height':512,'caption':image_alt}
            structure={'@type':'BlogPosting' if post else 'Blog','headline' if post else 'name':headline,'description':description,'url':url,'inLanguage':tag,'image':image_object,'publisher':publisher}
            if post:
                structure.update(datePublished=post['date'], author=publisher,mainEntityOfPage={'@type':'WebPage','@id':url},isPartOf={'@type':'Blog','name':label,'url':base+path(locale)})
            else:
                structure['blogPost']=[
                    {'@type':'BlogPosting','headline':a['translations'][locale]['title'],'url':base+path(locale,a['slug']),'datePublished':a['date'],'inLanguage':tag}
                    for a in sorted(articles,key=lambda a:a['date'],reverse=True)
                ]
            crumbs=[{'@type':'ListItem','position':1,'name':brand,'item':base+canon(locale)},
                    {'@type':'ListItem','position':2,'name':label,'item':base+path(locale)}]
            if post:
                crumbs.append({'@type':'ListItem','position':3,'name':copy['title'],'item':url})
            data=json.dumps({'@context':'https://schema.org','@graph':[structure,{'@type':'BreadcrumbList','itemListElement':crumbs}]},ensure_ascii=False).replace('<','\\u003c')
            beacon=re.search(r"<script type='module' src='https://static.cloudflareinsights.com/[^\n]*",g)[0]
            files[root/target.strip('/')/'index.html']='''<!doctype html>
<html lang="{tag}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title><meta name="description" content="{desc}">
<link rel="canonical" href="{url}">
{links}
{metadata}
<meta name="twitter:card" content="summary"><meta name="twitter:title" content="{title}"><meta name="twitter:description" content="{desc}"><meta name="twitter:image" content="{image}"><meta name="twitter:image:alt" content="{image_alt}">
<link rel="image_src" href="{image}">
<link rel="icon" href="/icon_1024.png"><link rel="stylesheet" href="{site_css}"><link rel="stylesheet" href="/guides/guide.css"><link rel="stylesheet" href="{blog_css}"><style>{lang_css}</style>
<link rel="stylesheet" href="/language-menu.css?v=20261231"><script src="/language-menu.js?v=20261231" defer></script>
<script type="application/ld+json">{data}</script></head>
<body class="noti-guide">{header}<main class="post-shell">{content}</main>
<footer class="guide-footer"><div class="guide-footer-inner"><a href="{home}"><img src="/icon_1024.png" width="28" height="28" alt="">{brand}</a><a href="{home}">{home_label}</a><a href="{blog}">{label}</a></div></footer>
{beacon}
</body></html>
'''.format(site_css=site_css,blog_css=blog_css,lang_css=lang_css,tag=tag,title=escape(title,quote=True),desc=escape(description,quote=True),url=url,links=links,metadata=metadata,image=image,image_alt=escape(image_alt,quote=True),data=data,header=header,content=content,home=canon(locale),brand=brand,home_label=escape(copy['home']),blog=path(locale),label=escape(label),beacon=beacon)
    return files
