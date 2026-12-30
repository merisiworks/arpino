(() => {
  let scheduled = false;
  let previous = 0;
  const report = () => {
    scheduled = false;
    const body = document.body;
    const style = getComputedStyle(body);
    const height = Math.ceil(body.getBoundingClientRect().height +
      parseFloat(style.marginTop || 0) + parseFloat(style.marginBottom || 0));
    if (Number.isFinite(height) && height >= 320 && height <= 30000 && height !== previous) {
      previous = height;
      parent.postMessage({ type: 'arpino-tutorial:height:v1', height }, '*');
    }
  };
  const schedule = () => {
    if (!scheduled) {
      scheduled = true;
      requestAnimationFrame(report);
    }
  };
  new ResizeObserver(schedule).observe(document.body);
  addEventListener('load', schedule);
  schedule();
})();
