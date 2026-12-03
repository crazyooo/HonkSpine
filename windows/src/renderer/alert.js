function render(s) {
  document.body.classList.toggle('corner', s.settings.corner);
  document.querySelector('#charge').value = s.recovery;
  document.querySelector('#message').textContent =
    s.caption || '轻轻收下巴，放松肩膀。';
}
window.goose.observe(render);
window.goose.state().then(render);
document.querySelectorAll('[data-act]').forEach(
  (button) =>
    (button.onclick = async () => {
      const result = await window.goose.action(button.dataset.act);
      document.querySelector('#notice').textContent = result || '';
    })
);
window.onkeydown = (e) => {
  if (e.key === 'Escape') void window.goose.action('dismiss');
};
