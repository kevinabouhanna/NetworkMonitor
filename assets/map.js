// The Connections map, moving (#988): white dots travel the arcs over the still
// picture, as in the app. Without this file, or with Reduce Motion, the picture stands still.
(() => {
// MAPS: written by Scripts/site-map.py on main.
const BEAT = 1.8, MAPS = {
  "map": {"width":1040,"height":500,"arcs":[[567.2,430.9,624.1,249.2,504.5,108.9,5.0,0.55],[500.6,104.3,571.8,259.9,567.4,424.9,5.0,0.12],[920.8,407.4,790.5,145.3,506.6,105.1,5.0,0.0],[500.6,104.3,744.2,209.4,916.8,402.9,5.0,0.57],[747.7,200.6,651.6,82.0,506.6,103.4,5.0,0.41],[500.6,104.3,635.7,122.8,742.8,197.2,5.0,0.98],[330.3,354.9,345.4,182.0,495.3,107.0,5.0,0.28],[500.6,104.3,386.0,209.6,332.4,349.3,5.0,0.85],[238.8,59.1,382.6,7.0,496.0,100.5,5.0,0.42],[500.6,104.3,375.1,50.3,244.7,58.7,5.0,0.99],[538.3,43.7,494.7,58.6,499.9,98.4,5.0,0.42],[500.6,104.3,509.1,67.5,533.7,47.5,5.0,0.99],[911.2,144.6,716.8,14.0,506.2,102.0,5.0,0.74],[500.6,104.3,710.5,78.1,905.5,142.8,5.0,0.31],[838.9,294.8,721.4,107.9,506.6,104.4,5.0,0.44],[500.6,104.3,691.4,161.1,834.4,290.7,5.0,0.01],[472.6,82.0,499.4,77.0,500.4,98.3,5.0,0.32],[500.6,104.3,492.0,86.4,478.4,83.3,5.0,0.89],[519.8,89.2,499.2,82.7,500.2,98.3,5.0,0.77],[500.6,104.3,505.6,90.9,515.1,89.7,5.0,0.34],[205.1,131.2,345.3,34.9,495.1,101.9,5.6,0.18],[500.6,104.3,349.7,83.0,210.8,129.3,5.0,0.75]]},
  "map-phone": {"width":360,"height":240,"arcs":[[199.4,193.7,228.0,124.0,178.7,75.4,5.0,0.55],[174.4,71.2,204.2,128.9,199.8,187.7,5.0,0.12],[332.0,184.8,287.5,80.5,180.4,71.7,5.0,0.0],[174.4,71.2,267.6,108.0,328.1,180.2,5.0,0.57],[267.1,107.3,233.7,55.8,180.2,69.7,5.0,0.41],[174.4,71.2,226.2,75.2,262.3,103.6,5.0,0.98],[110.5,165.2,110.0,96.1,168.8,73.3,5.0,0.28],[174.4,71.2,128.8,108.9,112.4,159.5,5.0,0.85],[76.2,54.2,131.4,27.3,170.2,66.9,5.0,0.42],[174.4,71.2,127.9,47.8,82.1,53.5,5.0,0.99],[188.5,48.5,165.8,50.1,172.1,65.6,5.0,0.42],[174.4,71.2,174.9,55.7,184.0,50.9,5.0,0.99],[328.4,86.3,256.2,29.8,179.7,68.5,5.0,0.74],[174.4,71.2,253.4,58.2,322.7,84.2,5.0,0.31],[301.2,142.6,260.9,66.0,180.4,70.8,5.0,0.44],[174.4,71.2,247.5,89.7,297.0,138.4,5.0,0.01],[163.9,62.8,178.6,55.1,175.8,65.8,5.0,0.32],[174.4,71.2,173.1,62.0,167.0,62.5,5.0,0.89],[181.6,65.5,169.2,57.2,172.7,66.5,5.0,0.77],[174.4,71.2,174.3,63.7,179.2,64.9,5.0,0.34],[63.6,81.3,115.5,37.7,169.2,68.2,5.6,0.18],[174.4,71.2,117.5,60.0,69.1,79.1,5.0,0.75]]},
};
// END MAPS
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  document.querySelectorAll('.map').forEach(map => {
    const picture = map.querySelector('img'), canvas = map.querySelector('canvas'), ink = canvas.getContext('2d');
    // An older site.css, kept by the browser, doesn't lay the canvas over the picture.
    if (getComputedStyle(canvas).position !== 'absolute') return;
    let shown = false, frame = 0;
    const draw = now => {
      frame = requestAnimationFrame(draw);
      // No dots before the picture is there.
      if (!picture.complete || !picture.naturalWidth) { ink.setTransform(1, 0, 0, 1, 0, 0); return ink.clearRect(0, 0, canvas.width, canvas.height); }
      // The picture the browser chose for this width.
      const { width, height, arcs } = MAPS[picture.currentSrc.includes('map-phone') ? 'map-phone' : 'map'];
      const dense = Math.min(devicePixelRatio || 1, 2);
      const across = Math.round(canvas.clientWidth * dense), down = Math.round(across * height / width);
      if (canvas.width !== across || canvas.height !== down) { canvas.width = across; canvas.height = down; }
      const scale = across / width;
      ink.setTransform(scale, 0, 0, scale, 0, 0);
      ink.clearRect(0, 0, width, height);
      ink.fillStyle = '#fff';
      for (const [ax, ay, bx, by, cx, cy, size, seed] of arcs) {
        const t = (now / 1000 / BEAT + seed) % 1, u = 1 - t;
        ink.beginPath();
        ink.arc(u * u * ax + 2 * u * t * bx + t * t * cx, u * u * ay + 2 * u * t * by + t * t * cy, size / 2, 0, 7);
        ink.fill();
      }
    };
    // Only while it's on screen; a hidden tab stops the frames by itself.
    const run = () => {
      cancelAnimationFrame(frame);
      if (shown && !still.matches) frame = requestAnimationFrame(draw);
      else { ink.setTransform(1, 0, 0, 1, 0, 0); ink.clearRect(0, 0, canvas.width, canvas.height); }
    };
    still.addEventListener('change', run);
    if ('IntersectionObserver' in window) new IntersectionObserver(seen => { shown = seen.at(-1).isIntersecting; run(); }).observe(map);
  });
})();
