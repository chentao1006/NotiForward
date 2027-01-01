"""Validate the source-derived SEO and structured data of every blog URL."""
from html import unescape
from urllib.parse import urlsplit
from xml.etree import ElementTree
from struct import unpack
import json
from build import ROOT,BASE,LANGS,DEFAULT,Parsed,canonical_path,guides_path,blog_downloads,blog_nav
import blog

def get_pages():
    return blog.page_files(ROOT,BASE,LANGS,canonical_path,guides_path,blog_downloads,blog_nav)

def validate(html,loc,post,sitemap_urls):
    url=BASE+blog.path(loc,post['slug'] if post else '')
    copy=(post or blog.posts(ROOT)[0])['translations'][loc]
    label=copy['blog']
    brand={'zh':'知会','zh-hant':'知會'}.get(loc,'NotiForward')
    tag=LANGS[loc][0]
    title=brand+' – '+(copy['title'] if post else blog.INDEX_SEO[loc][0])
    description=copy['summary'] if post else blog.INDEX_SEO[loc][1]
    nodes=Parsed(html).tags
    assert [a['lang'] for t,a,*_ in nodes if t=='html']==[tag]
    assert [unescape(html[y:z]) for t,a,x,y,z,w in nodes if t=='title']==[title]
    assert [unescape(html[y:z]) for t,a,x,y,z,w in nodes if t=='h1']==[copy['title'] if post else label]
    assert [a['href'] for t,a,*_ in nodes if a.get('rel')=='canonical']==[url]
    supported=[l for l in LANGS if not post or l in post['translations']]
    alternates={LANGS[l][0]:BASE+blog.path(l,post['slug'] if post else '') for l in supported}
    alternates['x-default']=BASE+blog.path('en' if 'en' in supported else supported[0],post['slug'] if post else '')
    assert {a['hreflang']:a['href'] for t,a,*_ in nodes if t=='link' and a.get('rel')=='alternate'}==alternates
    assert all(v in sitemap_urls for v in alternates.values())
    assert len(sitemap_urls)==len(set(sitemap_urls))
    meta={a.get('property',a.get('name')):a.get('content') for t,a,*_ in nodes if t=='meta'}
    icon=BASE+'/assets/share-app-icon.png'
    alt=blog.INDEX_SEO[loc][2]
    for key,val in {
        'description':description,'og:type':'article' if post else 'website',
        'og:title':title,'og:site_name':brand,'og:description':description,'og:url':url,
        'og:image':icon,'og:image:secure_url':icon,'og:image:width':'512','og:image:height':'512',
        'og:image:type':'image/png','og:image:alt':alt,'og:locale':blog.INDEX_SEO[loc][3],
        'twitter:card':'summary','twitter:title':title,'twitter:description':description,'twitter:image':icon,'twitter:image:alt':alt,
    }.items():
        assert meta.get(key)==val,(loc,key,meta.get(key))
    assert not any('noindex' in (a.get('content') or '').lower() for t,a,*_ in nodes if t=='meta')
    assert {a['content'] for t,a,*_ in nodes if a.get('property')=='og:locale:alternate'}=={blog.INDEX_SEO[l][3] for l in supported if l!=loc}
    payloads=[json.loads(html[y:z]) for t,a,x,y,z,w in nodes if t=='script' and a.get('type')=='application/ld+json']
    assert len(payloads)==1 and payloads[0]['@context']=='https://schema.org'
    graph={n['@type']:n for n in payloads[0]['@graph']}
    entity=graph['BlogPosting' if post else 'Blog']
    assert len(graph)==2
    assert entity['url']==url and entity['inLanguage']==tag and entity['description']==description
    assert entity['image']['url']==icon and entity['publisher']['logo']['url']==icon
    assert entity['publisher']['name']==brand and entity['publisher']['url']==BASE+canonical_path(loc)
    crumbs=graph['BreadcrumbList']['itemListElement']
    assert [v['position'] for v in crumbs]==list(range(1,len(crumbs)+1))
    assert [v['item'] for v in crumbs]==[BASE+canonical_path(loc),BASE+blog.path(loc)]+([url] if post else [])
    assert [v['name'] for v in crumbs]==[brand,label]+([copy['title']] if post else [])
    if post:
        assert entity['headline']==copy['title']
        assert entity['mainEntityOfPage']['@id']==url and entity['isPartOf']['url']==BASE+blog.path(loc)
        assert entity['datePublished']==post['date'] and meta['article:published_time']==post['date']
        assert post['date'] in [a['datetime'] for t,a,*_ in nodes if t=='time']
        assert entity['author']['name']==brand
        assert 'dateModified' not in entity
    else:
        expected={BASE+blog.path(loc,a['slug']) for a in blog.posts(ROOT) if loc in a['translations']}
        assert {a['url'] for a in entity['blogPost']}==expected
        assert expected<={BASE+a['href'] for t,a,*_ in nodes if t=='a' and a.get('class')=='post-card'}
    return title

def sitemap_urls(xml):
    return [e.text for e in ElementTree.fromstring(xml).findall('.//{http://www.sitemaps.org/schemas/sitemap/0.9}loc')]

def verify_local():
    pages=get_pages()
    urls=sitemap_urls((ROOT/'sitemap.xml').read_text())
    robots=(ROOT/'robots.txt').read_text()
    assert 'Sitemap: '+BASE+'/sitemap.xml' in robots and 'Allow: /' in robots and 'Disallow:' not in robots
    icon=(ROOT/'assets/share-app-icon.png').read_bytes()
    assert icon.startswith(b'\x89PNG\r\n\x1a\n') and unpack('>II',icon[16:24])==(512,512)
    titles=[]
    for loc in LANGS:
        for post in [None,*[p for p in blog.posts(ROOT) if loc in p['translations']]]:
            path=ROOT/blog.path(loc,post['slug'] if post else '').strip('/')/'index.html'
            assert pages[path]==path.read_text()
            titles.append(validate(path.read_text(),loc,post,urls))
    assert len(titles)==len(set(titles))==len(pages)
    alias=ROOT/'blog/index.html'
    assert alias.read_text()==(ROOT/blog.path(DEFAULT).strip('/')/'index.html').read_text()
    assert BASE+'/blog/' not in urls
    print(f'{len(titles)} canonical blog URLs: titles, descriptions, localized social metadata, Blog/BlogPosting and breadcrumbs, sitemap/robots, real icon, and canonical alias verified.')
if __name__=='__main__': verify_local()
