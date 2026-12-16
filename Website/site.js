    const duo = document.querySelector('.duo');
    const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');
    const startOpen = location.hash === '#open';
    let observer, frame, reveal;
    let finished = startOpen;

    function showDrawer(open, animate = true) {
      duo.classList.toggle('animated', animate && !reduceMotion.matches);
      duo.setAttribute('aria-expanded', String(open));
      duo.querySelector('.hint span').textContent = open ? 'Close the Duo' : 'Open the Duo';
      duo.setAttribute('aria-label', open
        ? 'Close the Duo to return to the Pixie P80 camera'
        : 'Open the Duo to see the print drawer');
    }

    // A script-free preview shows the drawer. Paint the camera first when interactive.
    showDrawer(startOpen, false);

    function stopWatching() {
      finished = true;
      observer?.disconnect();
      clearTimeout(reveal);
      cancelAnimationFrame(frame);
      document.removeEventListener('visibilitychange', checkPosition);
      window.removeEventListener('scroll', checkPosition);
      window.removeEventListener('resize', checkPosition);
      window.removeEventListener('pageshow', checkPosition);
    }

    function inView() {
      const rect = duo.getBoundingClientRect();
      return !document.hidden && rect.width > 0 && rect.height > 0 &&
        rect.bottom > 0 && rect.top < innerHeight && rect.right > 0 && rect.left < innerWidth;
    }

    function checkPosition() {
      if (finished || frame || reveal || !inView()) return;
      // Allow one paint of the folded camera, then turn it as it enters the viewport.
      frame = requestAnimationFrame(() => {
        frame = requestAnimationFrame(() => {
          frame = 0;
          if (finished || !inView()) return;
          reveal = setTimeout(() => {
            reveal = 0;
            if (finished || !inView() || reduceMotion.matches) return;
            stopWatching();
            showDrawer(true);
          }, 1500);
        });
      });
    }

    function previewOnce() {
      if (finished || reduceMotion.matches) return;
      if ('IntersectionObserver' in window) {
        observer = new IntersectionObserver(checkPosition, {threshold: [0, .01]});
        observer.observe(duo);
      }
      document.addEventListener('visibilitychange', checkPosition);
      window.addEventListener('scroll', checkPosition, {passive: true});
      window.addEventListener('resize', checkPosition);
      window.addEventListener('pageshow', checkPosition);
      checkPosition();
    }

    duo.addEventListener('click', () => {
      stopWatching();
      showDrawer(duo.getAttribute('aria-expanded') !== 'true');
    });

    // Keep the closed camera as a still if either side fails to load.
    const sides = Array.from(duo.querySelectorAll('.hinge img'));
    function enableDuo() {
      if (!duo.disabled || !sides.every(image => image.complete && image.naturalWidth)) return;
      duo.disabled = false;
      duo.classList.add('ready');
      if (!startOpen) previewOnce();
    }
    for (const image of sides) image.addEventListener('load', enableDuo, { once: true });
    enableDuo();

    const gallery = document.querySelector('.gallery');
    const cameras = Array.from(gallery.querySelectorAll('details'));
    const instructions = document.querySelector('.gallery-heading p');
    const manualHint = instructions.textContent;
    const canHover = matchMedia('(hover: hover)');
    const scrollPreview = matchMedia('(hover: none) and (pointer: coarse) and (prefers-reduced-motion: no-preference)');
    let current, pending;

    // Only a click, tap or keypress changes the native open state.
    function preview(camera) {
      if (current === camera) return;
      current?.removeAttribute('data-preview');
      current = camera;
      if (current && !current.open) current.setAttribute('data-preview', '');
    }

    for (const camera of cameras) {
      // Leave the camera in place while a lazy-loaded print is on its way.
      const photo = camera.querySelector('img.sample');
      if (photo && !photo.complete) {
        camera.classList.add('loading');
        const ready = () => camera.classList.remove('loading');
        photo.addEventListener('load', ready, {once: true});
        photo.addEventListener('error', ready, {once: true});
      }
      camera.addEventListener('pointerenter', event => {
        if (event.pointerType === 'mouse') preview(camera);
      });
      camera.addEventListener('pointerleave', event => {
        if (event.pointerType === 'mouse' && current === camera) preview();
      });
      // Closing a print wins until the pointer or scroll position moves on.
      camera.addEventListener('toggle', () => camera.removeAttribute('data-preview'));
    }

    function cameraAtCenter() {
      const screen = window.visualViewport;
      const center = screen ? screen.offsetTop + screen.height / 2 : innerHeight / 2;
      const bounds = gallery.getBoundingClientRect();
      if (center < bounds.top || center >= bounds.bottom) return;

      // Share each row's travel across the midpoint from left to right.
      const halfGap = parseFloat(getComputedStyle(gallery).rowGap) / 2;
      const row = cameras.filter(camera => {
        const rect = camera.getBoundingClientRect();
        return rect.top - halfGap <= center && center < rect.bottom + halfGap;
      });
      if (!row.length) return;
      const {top, height} = row[0].getBoundingClientRect();
      const progress = (center - top + halfGap) / (height + 2 * halfGap);
      return row[Math.floor(progress * row.length)];
    }

    function trackCenter() {
      if (!scrollPreview.matches || pending) return;
      pending = requestAnimationFrame(() => {
        pending = 0;
        if (scrollPreview.matches) preview(cameraAtCenter());
      });
    }

    function setPreviewMode() {
      preview();
      instructions.textContent = canHover.matches
        ? 'Hover over a camera to see its photo. Click to keep it open.'
        : scrollPreview.matches
          ? 'Scroll to see each camera’s photo. Tap to keep it open.'
          : manualHint;
      trackCenter();
    }

    canHover.addEventListener('change', setPreviewMode);
    scrollPreview.addEventListener('change', setPreviewMode);
    window.addEventListener('scroll', trackCenter, {passive: true});
    window.addEventListener('resize', trackCenter);
    window.addEventListener('pageshow', trackCenter);
    window.visualViewport?.addEventListener('resize', trackCenter);
    document.fonts.ready.then(trackCenter);
    setPreviewMode();
