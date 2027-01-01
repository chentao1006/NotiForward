"""Verify every supported locale's raw HTML, links and sitemap."""
from pathlib import Path
from urllib.parse import urlsplit
from xml.etree import ElementTree
import sys,json,re
sys.dont_write_bytecode=True
from build import BASE,DEFAULT,LANGS,Parsed,canonical_path,guides_path,ROOT,SHARE_COPY
paths={'/':DEFAULT,**{v[2]:k for k,v in LANGS.items()}}
alternates={v[0]:BASE+canonical_path(l) for l,v in LANGS.items()}|{'x-default':BASE+'/'}
assert {guides_path(l).split('/')[2] for l in LANGS}=={f.name for f in (ROOT/'guides').iterdir() if f.is_dir()}
titles={}; heads={}; descriptions={}
for path,loc in paths.items():
    f=ROOT/path.lstrip('/')/'index.html'; s=f.read_text()
    tags=Parsed(s).tags
    assert [a['lang'] for t,a,*_ in tags if t=='html']==[LANGS[loc][0]]
    h1=[s[y:z] for t,a,x,y,z,w in tags if t=='h1']
    assert len(h1)==1 and h1[0].strip()
    heads[loc]=h1[0].strip()
    titles[loc]=next(s[y:z] for t,a,x,y,z,w in tags if t=='title').strip()
    descriptions[loc]=next(a['content'] for t,a,*_ in tags if t=='meta' and a.get('name')=='description')
    assert [a['href'] for t,a,*_ in tags if a.get('rel')=='canonical']==[BASE+canonical_path(loc)]
    assert {a['hreflang']:a['href'] for t,a,*_ in tags if t=='link' and a.get('rel')=='alternate'}==alternates
    assert {a['hreflang']:a['href'] for t,a,*_ in tags if t=='a' and a.get('data-homepage-language')}=={v[0]:v[2] for v in LANGS.values()}
    metadata={a.get('property',a.get('name')):a.get('content') for t,a,*_ in tags if t=='meta'}
    assert metadata['og:url']==BASE+canonical_path(loc)
    assert (metadata['og:title'],metadata['og:description'])==SHARE_COPY[loc]
    assert (ROOT/metadata['og:image'].removeprefix(BASE+'/')).is_file()
    assert metadata['twitter:card']=='summary' and metadata['og:image:width']==metadata['og:image:height']=='512'
    apps=[json.loads(s[y:z]) for t,a,x,y,z,w in tags if t=='script' and a.get('type')=='application/ld+json']
    assert len(apps)==1 and apps[0]['@type']=='SoftwareApplication'
    assert apps[0]['offers']['price']==0 and apps[0]['url']==BASE+canonical_path(loc)
    assert apps[0]['downloadUrl']=='https://apps.apple.com/app/id6826877013'
    gallery=[a for t,a,*_ in tags if t=='img' and '/AppStore/captures/' in a.get('src','') and a.get('loading')=='lazy' and a.get('alt')]
    folder=LANGS[loc][0]
    expected={f'/AppStore/captures/v1.4.6/{folder}/{n}.png' for n in ('01','02')}
    assert len(gallery)==2 and {item['src'] for item in gallery}==expected
    assert apps[0]['screenshot']==BASE+f'/AppStore/captures/v1.4.6/{folder}/01.png'
    for item in gallery:
        from struct import unpack
        data=(ROOT/item['src'].lstrip('/')).read_bytes()
        assert data.startswith(b'\x89PNG\r\n\x1a\n')
        assert unpack('>II',data[16:24])==(int(item['width']),int(item['height']))==(1300,1160)
    footer=s.split('<footer',1)[1].split('</footer>',1)[0]
    assert 'data-homepage-language=' not in footer and 'href="/guides/' not in footer
    before=s.split('<main',1)[0] if '<main' in s else s.split('</nav>',1)[0]
    assert 'href="'+guides_path(loc)+'"' in before
    assert 'site-language' in before
    assert 'apps.apple.com/app/id6826877013' not in s.split('<nav class="navbar">',1)[1].split('</nav>',1)[0], 'Top navigation must not contain a download button'
    assert s.split('<main',1)[1].count('class="app-store-badge"') >= 2, 'Keep body download buttons'
    assert s.count('static.cloudflareinsights.com/beacon.min.js')==1
    for t,a,*_ in tags:
        for key in ('src','href'):
            val=a.get(key)
            if not val: continue
            if val.startswith('#'):
                fragment=val[1:]
                assert not fragment or any(at.get('id')==fragment for _,at,*_ in tags),(f,val)
                continue
            parsed=urlsplit(val)
            if parsed.netloc or parsed.scheme: continue
            assert val.startswith('/'),(f,val)
            target=ROOT/parsed.path.lstrip('/')
            assert target.is_file() or (target/'index.html').is_file(),(f,val)
    print(f'Static HTML checked: {BASE+path}')
assert all(len(set(data.values()))==len(LANGS) for data in (titles,heads,descriptions))
xml=ElementTree.parse(ROOT/'sitemap.xml')
urls=[el.text for el in xml.findall('.//{http://www.sitemaps.org/schemas/sitemap/0.9}loc')]
for key,(_,_,path) in LANGS.items():
    assert BASE+canonical_path(key) in urls
    assert (BASE+path in urls)==(key!=DEFAULT)
assert len(urls)==len(set(urls))
print('Unique localized homepage H1, title and description; reciprocal locale menu, locales match guides, canonical-only sitemap.')

# Blog: verify each locale is reachable from the homepage and every published
# article has the right canonical URL, available translations, and working links.
import blog
from build import blog_downloads,blog_nav
blogfiles=blog.page_files(ROOT,BASE,LANGS,canonical_path,guides_path,blog_downloads,blog_nav)
assert (ROOT/'blog/index.html').read_text()==blogfiles[ROOT/blog.path(DEFAULT).strip('/')/'index.html']
for path,loc in paths.items():
    html=(ROOT/path.lstrip('/')/'index.html').read_text()
    assert f'href="{blog.path(loc)}" class="blog-nav"' in html
for file,expected in blogfiles.items():
    html=file.read_text()
    assert html==expected
    url=BASE+'/'+str(file.relative_to(ROOT).parent)+'/'
    tags=Parsed(html).tags
    assert [a['href'] for t,a,*_ in tags if a.get('rel')=='canonical']==[url]
    assert url in urls
    assert len([a for t,a,*_ in tags if t=='h1'])==1
    for t,a,*_ in tags:
        val=a.get('href',a.get('src',''))
        if val.startswith('/'):
            target=ROOT/urlsplit(val).path.lstrip('/')
            assert target.is_file() or (target/'index.html').is_file(),(file,val)
        if t=='link' and a.get('rel')=='alternate':
            target=ROOT/urlsplit(val).path.lstrip('/')/'index.html'
            assert target in blogfiles and url in target.read_text()
    assert 'assets/share-app-icon.png' in html
    assert re.search(r'/blog/blog.css\?v=[a-f0-9]{12}',html)
    assert 'class="navbar"' in html and 'class="site-language"' in html
    assert 'data-homepage-language=' not in html
print(f'{len(blogfiles)} canonical localized blog pages checked; every homepage links to its blog.')

# The visible index abstract is long and localized; SEO stays concise.
import re
from html import escape
for post in blog.posts(ROOT):
    for loc,copy in post['translations'].items():
        abstract=copy['abstract']
        if loc in ('zh','zh-hant'):
            assert len(re.findall(r'[\u4e00-\u9fff]',abstract))>=200,loc
        elif loc in ('ja','ko'):
            assert len(abstract)>=400,loc
        else:
            assert len(abstract.split())>=150,loc
        index=blogfiles[ROOT/blog.path(loc).strip('/')/'index.html']
        assert f'<p class="post-abstract">{escape(abstract)}</p>' in index
        article=blogfiles[ROOT/blog.path(loc,post['slug']).strip('/')/'index.html']
        assert escape(copy['summary'],quote=True) in article.split('</head>')[0]
        assert escape(abstract) not in article.split('</head>')[0]
        tail=article.split('<aside class="post-download">')[1].split('</aside>')[0]
        assert escape(copy['download_title']) in tail and escape(copy['download_intro']) in tail
        home=(ROOT/canonical_path(loc).strip('/')/'index.html').read_text()
        hero=home.split('<div class="hero-btns">',1)[1].split('</div>',1)[0]
        def badge_targets(markup):
            return {(a['href'],a.get('src')) for t,a,*_ in Parsed(markup).tags if t=='a' and a.get('class')=='app-store-badge'}, {a['src'] for t,a,*_ in Parsed(markup).tags if t=='img' and '/assets/app-store/' in a.get('src','')}
        assert badge_targets(tail)==badge_targets(hero) and badge_targets(tail)[0]
        assert 'post-download' not in article.split('<main',1)[0]
        assert 'github.com' not in tail
print('Long localized abstracts, concise SEO, and matching article-end official download badges verified.')

for p in blog.posts(ROOT):
    for loc,copy in p['translations'].items():
        index=blogfiles[ROOT/blog.path(loc).strip('/')/'index.html']
        card=index.split('<a class="post-card"',1)[1].split('</a>',1)[0]
        assert '<img' not in card
        assert re.search(r'<div class="post-card-content"[^>]*><time[^>]*>.*?</time><h2>.*?</h2><p class="post-abstract">.*?</p></div>',card)
        assert 'grid-column:1/-1' in card
print('Single wrapper list cards, applicable cached-CSS fallback, versioned CSS and common site nav verified.')

assert '<span>知會</span>' in (ROOT/'zh-hant/index.html').read_text().split('</nav>',1)[0]
assert '<span>知會</span>' in (ROOT/'blog/zh-hant/index.html').read_text().split('</nav>',1)[0]
from check_blog_seo import verify_local
verify_local()
