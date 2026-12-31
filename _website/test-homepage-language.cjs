const {strict: assert} = require('node:assert');
const {readFileSync} = require('node:fs');
const {runInNewContext} = require('node:vm');
const read = path => readFileSync(path.slice(1)+'index.html','utf8');
const lang = read('/').includes('<html lang="en">') ? 'en' : 'zh';
const other = lang === 'en' ? 'zh' : 'en';
const paths = {en:'/en/',zh:'/zh-hans/'};
function simulate(path, languages, saved, unavailable=false, language, legacy) {
  const url = new URL(path,'https://example.com');
  const script = read(url.pathname).match(/<script id="homepage-language">([\s\S]+?)<\/script>/)[1];
  let redirect, listener;
  runInNewContext(script, {
    URL, navigator:{languages, language},
    document:{addEventListener: (type, callback) => {assert.equal(type,'click'); listener=callback}},
    window:{location:{href:url.href,pathname:url.pathname,replace: path => redirect=path}},
    localStorage:{
      getItem: key => {if(unavailable) throw Error(); if (key === "lang") return legacy; assert.equal(key,"notiforward-manual-language-v2"); return saved},
      setItem: (key, value) => {if(unavailable) throw Error(); assert.equal(key,"notiforward-manual-language-v2"); saved=value},
    },
  });
  return {redirect, click: value => {
    listener({target:{closest: () => ({dataset:{homepageLanguage:value}})}});
    return saved;
  }};
}
assert.equal(simulate('/', [other,lang]).redirect, paths[other]);
assert.equal(simulate('/', [lang,other]).redirect, undefined);
assert.equal(simulate('/', ['ar-SA','ru-RU',other,lang]).redirect, paths[other]);
assert.equal(simulate('/', [], null, true, other).redirect, paths[other]);
assert.equal(simulate('/', ['ru-RU']).redirect, undefined);
assert.equal(simulate('/?x=7#download', [lang], other).redirect, paths[other]+'?x=7#download');
assert.equal(simulate('/?lang='+lang+'&x=7#download', [other], other).redirect, paths[lang]+'?x=7#download');
assert.equal(simulate(paths[other]+'?lang='+lang,[lang],lang).redirect, undefined);
assert.equal(simulate(paths[lang],[other],other).redirect, undefined);
const saved = simulate(paths[lang],[lang]).click(other);
assert.equal(saved, other);
assert.equal(simulate('/',[lang],saved).redirect, paths[other]);
assert.doesNotThrow(() => simulate(paths[lang],[],null,true).click(other));
console.log('Locale redirects and persistence verified.');
assert.equal(simulate('/', ['fr-CA','ja-JP']).redirect, '/fr/');
assert.equal(simulate('/', ['zh-Hant-TW','ja-JP']).redirect, '/zh-hant/');
assert.equal(simulate('/de/?lang=ja', ['fr-CA']).redirect, undefined);
assert.equal(simulate('/?lang=ko-KR&ref=browser#top', ['fr-CA'],'ja').redirect, '/ko/?ref=browser#top');
assert.equal(simulate('/', ['pt-BR','de-DE']).redirect, lang === 'en' ? '/de/' : '/pt-br/');

// An old bilingual page used to persist even an automatic choice. It is not a manual preference.
assert.equal(simulate('/', ['zh-CN','en-US'], null, false, 'zh-CN', 'en').redirect, undefined);
assert.equal(simulate('/', ['zh-Hans-CN','en-US'], null, false, 'zh-Hans-CN', 'en').redirect, undefined);
assert.equal(simulate('/', ['zh-CN-u-nu-hanidec','en-US'], null, false, 'zh-CN', 'en').redirect, undefined);
assert.equal(simulate('/', ['zh-HK','en-US'], null, false, 'zh-HK', 'en').redirect, '/zh-hant/');
assert.equal(simulate('/', ['en-US','zh-CN'], null, false, 'en-US', 'zh').redirect, '/en/');
assert.equal(simulate('/', ['zh-CN'], 'en', false, 'zh-CN', 'zh').redirect, '/en/');
console.log('Legacy auto-saved preference ignored; manual choice still preserved.');
