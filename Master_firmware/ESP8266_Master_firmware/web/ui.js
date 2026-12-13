'use strict';
const el = id => document.getElementById(id);
const ui = (() => {
  const key = 'duco.language';
  const version = new URL(document.currentScript.src).search;
  const menu = document.createElement('select');
  menu.id = 'language';
  menu.add(new Option('English','en'));
  menu.add(new Option('Español','es'));
  menu.options[0].lang = 'en';
  menu.options[1].lang = 'es';
  const pageTitle = document.title.split(' · ');
  const messages = new Map();
  let dictionary, spanish = false;

  // Capture only the original page, before user data or pool events arrive.
  const labels = [];
  const walker = document.createTreeWalker(document.querySelector('main'), NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const node = walker.currentNode;
    if (node.data.trim()) labels.push([node, node.data]);
  }
  const attributes = [];
  for (const name of ['aria-label','placeholder']) {
    for (const item of document.querySelectorAll('['+name+']')) {
      attributes.push([item, name, item.getAttribute(name)]);
    }
  }
  document.querySelector('.language').append(menu);

  function t(text) {
    if (!spanish || !text) return text;
    if (Object.prototype.hasOwnProperty.call(dictionary,text)) return dictionary[text];
    // Keep numeric error details and the pool's own rejection reason intact.
    if (text.startsWith('Profile ')) return text.replace(/^Profile /,'Perfil ')
      .replace(/ · BAD without a reason$/,' · BAD sin motivo adicional');
    if (text.startsWith('Invalid pool selector response (')) {
      return text.replace('Invalid pool selector response','Selector sin respuesta válida');
    }
    if (text.startsWith('Not enough RAM for TLS ')) {
      return text.replace('Not enough RAM for TLS','RAM insuficiente para TLS')
        .replace('Free ','Libres ').replace('largest block','bloque mayor');
    }
    return text.replace(/^(BEGIN|TAIL|START): (.+) \(ACK=(.+), attempts=(\d+)\)$/,
      (_,stage,reason,ack,tries)=>stage+': '+t(reason)+' (ACK='+ack+', intentos='+tries+')');
  }
  function say(node, text) {
    messages.set(node, text);
    node.textContent = t(text);
  }
  function error(node, err) {
    say(node, err instanceof TypeError ? 'Network request failed. Please retry.' : err.message);
  }
  function paint() {
    document.documentElement.lang = menu.value = spanish ? 'es' : 'en';
    menu.setAttribute('aria-label',t('Language'));
    document.title = [t(pageTitle[0]),...pageTitle.slice(1)].join(' · ');
    for (const [node, original] of labels) {
      if (node.isConnected) node.data = original.replace(original.trim(),()=>t(original.trim()));
    }
    for (const [item, name, original] of attributes) item.setAttribute(name,t(original));
    for (const [node, original] of messages) node.textContent = t(original);
    if (api.changed) api.changed();
  }
  async function selectLanguage(lang) {
    menu.disabled = true;
    try {
      if (lang === 'es' && !dictionary) {
        const response = await fetch('/es.json'+version);
        if (!response.ok) throw Error();
        dictionary = await response.json();
      }
      spanish = lang === 'es';
      paint();
      try { localStorage.setItem(key,menu.value); }
      catch {
        for (const link of document.querySelectorAll('nav a, .settings-menu a')) link.search = '?lang='+menu.value;
      }
      el('languageError')?.remove();
    } catch {
      spanish = false;
      paint();
      const message = el('languageError') || document.createElement('small');
      message.id = 'languageError';
      message.setAttribute('role','status');
      message.textContent = 'Español no disponible. Vuelve a intentarlo.';
      menu.after(message);
    } finally {
      menu.disabled = false;
    }
  }
  const api = {t, say, error, get es(){return spanish;},
               get locale(){return spanish ? 'es-CL' : 'en-US';}};
  menu.onchange = () => selectLanguage(menu.value);
  menu.setAttribute('aria-label','Language');
  let saved = new URLSearchParams(location.search).get('lang');
  try { saved = saved || localStorage.getItem(key); } catch {}
  if (saved === 'es') selectLanguage(saved);
  return api;
})();
