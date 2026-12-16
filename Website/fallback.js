// A missing file should leave its camera name and the rest of the gallery usable.
    document.addEventListener('error', function (event) {
      const image = event.target;
      if (!(image instanceof HTMLImageElement)) return;
      const frame = image.closest('.frame');
      if (frame) {
        const note = document.createElement('span');
        note.className = image.className + ' unavailable';
        note.textContent = image.classList.contains('sample') ? 'Photo unavailable' : 'Camera image unavailable';
        image.replaceWith(note);
      } else if (image.closest('.print')) {
        image.closest('.print').hidden = true;
      } else if (image.closest('.duo')) {
        const duo = image.closest('.duo');
        duo.disabled = true;
        duo.classList.remove('ready');
        duo.setAttribute('aria-expanded', 'false');
        if (image.closest('.cover')) duo.classList.add('print-only');
      } else if (image.closest('picture')) {
        image.closest('picture').hidden = true;
      } else if (image.closest('.drawer')) {
        image.hidden = true;
      }
    }, true);
