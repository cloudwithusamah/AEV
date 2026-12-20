// Inside AEV: links to the rest of azureblog.co.uk open in the browser; tool links stay here.
(function () {
  document.documentElement.classList.add('in-aev');
  try { var t = parent.document.documentElement.dataset.theme; if (t) document.documentElement.dataset.theme = t; } catch (e) { }
  document.addEventListener('click', function (e) {
    var a = e.target.closest && e.target.closest('a[href]'); if (!a) return;
    var href = a.getAttribute('href'); if (!href || href.charAt(0) === '#') return;
    var tool = href.match(/^\/tools\/([a-z0-9-]+)\/?$/);
    e.preventDefault();
    if (tool) { try { parent.location.hash = '#/tool/' + tool[1]; } catch (x) { } return; }
    var url = /^https?:/.test(href) ? href : 'https://azureblog.co.uk' + href;
    try { parent.Host.send({ type: 'openUrl', url: url }); } catch (x) { }
  }, true);
})();
