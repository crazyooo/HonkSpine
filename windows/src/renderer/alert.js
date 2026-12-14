const $ = (id) => document.getElementById(id);
const cues = {
  塌腰: ['轻轻坐直', '腰背慢慢挺起，肩膀放松。'],
  乌龟颈: ['下巴往回收', '让头回到肩膀上方，眼睛平视。'],
  歪头: ['把头摆正', '双眼看平，放松脖子。'],
  缩脖: ['放松肩膀', '肩膀轻轻下沉，给脖子留点空间。'],
  高低肩: ['两肩放平', '身体回到正中，放松两边肩膀。'],
};

let previewStart, feedback = '';
function meter(seconds) {
  const value = Math.max(0, Math.min(2, seconds || 0));
  $('charge').value = value;
  $('time').textContent = value.toFixed(1) + ' / 2 秒';
  $('hint').textContent = value >= 2 ? '坐直了，继续保持！'
    : value > 0 ? '很好，保持一下…' : '坐直保持 2 秒，自动解除';
}
function demo(now) {
  if (previewStart === undefined) previewStart = now;
  const elapsed = (now - previewStart) / 1000;
  meter(elapsed - 4.5);
  if (elapsed < 6.5) requestAnimationFrame(demo);
}
function render(s) {
  if (!s.reminder) return;
  const { corner, preview, reason } = s.reminder;
  document.body.classList.toggle('corner', corner);
  document.body.hidden = false;
  $('tag').textContent = preview ? '静音预览' : '大鹅提醒';
  [$('cue').textContent, $('message').textContent] = cues[reason] || cues.塌腰;
  $('actions').hidden = preview;
  $('preview').hidden = !preview;
  document.querySelector('footer').hidden = preview;
  if (preview) {
    if (previewStart === undefined) demo(performance.now());
  } else {
    meter(s.recovery);
    const pending = !!s.reminder.confirming;
    $('bribe').hidden = $('cancel').hidden = !pending;
    $('request').hidden = pending;
    $('request').disabled = s.balance < 10;
    $('request').textContent = s.balance < 10 ? '免提醒 5 分钟 · 不足 10 XP' : '免提醒 5 分钟 · 花 10 XP ›';
    $('notice').textContent = feedback || (pending ? '继续监测，5 分钟内不弹窗' : '可用 ' + s.balance + ' XP');
    $('caption').textContent = s.caption || '';
    $('shortCaption').textContent = $('shortCaption').title = s.caption || '';
  }
}
window.goose.observe(render);
window.goose.state().then(render);
for (const button of document.querySelectorAll('[data-act]')) {
  button.onclick = async () => {
    try {
      feedback = '';
      const result = await window.goose.action(button.dataset.act);
      if (result) $('notice').textContent = feedback = result;
    } catch {
      $('notice').textContent = '操作未完成，请重试';
    }
  };
}
window.onkeydown = (e) => {
  if (e.key === 'Escape') void window.goose.action('dismiss');
};
