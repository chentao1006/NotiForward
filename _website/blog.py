"""Static blog. Keep article translations together in blog-posts.json."""
from html import escape
import json
import re
from hashlib import sha256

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
            title=copy['title'] if post else label
            description=copy['summary'] if post else ' · '.join(p['translations'][locale]['title'] for p in articles[:3])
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
            title=brand+' – '+title
            seo={'og:type':'article' if post else 'website','og:title':title,'og:description':description,'og:site_name':brand,'og:url':url,'og:image':image,'og:image:width':'512','og:image:height':'512'}
            metadata='\n'.join(f'<meta property="{k}" content="{escape(v,quote=True)}">' for k,v in seo.items())
            structure={'@context':'https://schema.org','@type':'BlogPosting' if post else 'Blog','headline' if post else 'name':title,'description':description,'url':url,'inLanguage':tag,'image':image}
            if post:
                structure.update(datePublished=post['date'],author={'@type':'Organization','name':'NotiForward','url':base},publisher={'@type':'Organization','name':'NotiForward','url':base},mainEntityOfPage=url)
            data=json.dumps(structure,ensure_ascii=False).replace('<','\\u003c')
            beacon=re.search(r"<script type='module' src='https://static.cloudflareinsights.com/[^\n]*",g)[0]
            files[root/target.strip('/')/'index.html']='''<!doctype html>
<html lang="{tag}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title><meta name="description" content="{desc}">
<link rel="canonical" href="{url}">
{links}
{metadata}
<meta name="twitter:card" content="summary"><meta name="twitter:title" content="{title}"><meta name="twitter:description" content="{desc}"><meta name="twitter:image" content="{image}">
<link rel="icon" href="/icon_1024.png"><link rel="stylesheet" href="{site_css}"><link rel="stylesheet" href="/guides/guide.css"><link rel="stylesheet" href="{blog_css}"><style>{lang_css}</style>
<link rel="stylesheet" href="/language-menu.css?v=20261231"><script src="/language-menu.js?v=20261231" defer></script>
<script type="application/ld+json">{data}</script></head>
<body class="noti-guide">{header}<main class="post-shell">{content}</main>
<footer class="guide-footer"><div class="guide-footer-inner"><a href="{home}"><img src="/icon_1024.png" width="28" height="28" alt="">{brand}</a><a href="{home}">{home_label}</a><a href="{blog}">{label}</a></div></footer>
{beacon}
</body></html>
'''.format(site_css=site_css,blog_css=blog_css,lang_css=lang_css,tag=tag,title=escape(title,quote=True),desc=escape(description,quote=True),url=url,links=links,metadata=metadata,image=image,data=data,header=header,content=content,home=canon(locale),brand=brand,home_label=escape(copy['home']),blog=path(locale),label=escape(label),beacon=beacon)
    return files
