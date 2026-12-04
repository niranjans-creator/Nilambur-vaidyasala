(() => {
 if ('serviceWorker' in navigator) window.addEventListener('load', () => navigator.serviceWorker.register('/service-worker.js').catch(console.warn));
 let promptEvent; const button = document.getElementById('nv-install');
 if (!button) return;
 const standalone = matchMedia('(display-mode: standalone)').matches || navigator.standalone;
 if (standalone) return;
 window.addEventListener('beforeinstallprompt', e => { e.preventDefault(); promptEvent = e; button.hidden = false; });
 if (/iPhone|iPad|iPod/.test(navigator.userAgent)) button.hidden = false;
 button.addEventListener('click', async () => { if(promptEvent) { const p = promptEvent; promptEvent = null; await p.prompt(); await p.userChoice; button.hidden = true; } else { alert('In Safari, tap Share, then Add to Home Screen.'); } });
 window.addEventListener('appinstalled', () => { button.hidden = true; promptEvent = null; });
})();
