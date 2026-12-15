const $ = (id) => document.getElementById(id);
const cues = {
  塌腰: ['轻轻坐直', '腰背慢慢挺起，肩膀放松。', '坐直啦！'],
  乌龟颈: ['下巴往回收', '让头回到肩膀上方，眼睛平视。', '收下巴！'],
  歪头: ['把头摆正', '双眼看平，放松脖子。', '头摆正！'],
  缩脖: ['放松肩膀', '肩膀轻轻下沉，给脖子留点空间。', '放松肩膀！'],
  高低肩: ['两肩放平', '身体回到正中，放松两边肩膀。', '两肩放平！'],
};

// Keep the PNG fallback visible while the packaged, local mascot is loading.
async function loadMascot() {
  const response = await fetch('../../assets/goose.svg');
  if (!response.ok) return;
  const svg = new DOMParser().parseFromString(await response.text(), 'image/svg+xml').documentElement;
  if (!svg.querySelector('#pupils')) return;
  const smile = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  smile.id = 'smile';
  smile.setAttribute('d', 'M214 190 Q244 144 268 190 M306 194 Q340 142 376 194');
  smile.setAttribute('fill', 'none');
  smile.setAttribute('stroke-width', '14');
  svg.appendChild(smile);
  $('mascot').replaceChildren(document.importNode(svg, true));
}
void loadMascot().catch(() => {});

let previewStart, feedback = '', vivid, previewing, cue;
function text(id, value) {
  const node = $(id);
  if (node.textContent !== value) node.textContent = value;
}
function meter(seconds, holding) {
  const value = Math.max(0, Math.min(2, seconds || 0));
  const active = vivid && holding;
  document.body.classList.toggle('holding', active);
  text('tag', previewing ? '静音预览' : active ? '姿势到位' : vivid ? '大鹅暴击' : '大鹅提醒');
  text('cue', active ? (value >= 2 ? '稳住了！' : '保持住！') : cue[vivid ? 2 : 0]);
  text('message', active ? '肩膀放松，保持自然呼吸。' : cue[1]);
  if ($('charge').value !== value) $('charge').value = value;
  text('time', (Math.floor(value * 10) / 10).toFixed(1) + ' / 2 秒');
  text('hint', value >= 2 ? '坐直了，继续保持！'
    : holding ? '很好，保持现在的姿势' : '坐直保持 2 秒，自动解除');
}
function demo(now) {
  if (!previewing) return;
  const elapsed = (now - previewStart) / 1000;
  meter(elapsed - 4.5, elapsed >= 4.5);
  if (elapsed < 6.5) requestAnimationFrame(demo);
}
function render(s) {
  if (!s.reminder) return;
  const { corner, preview, reason } = s.reminder;
  vivid = s.settings.vividReminders;
  previewing = preview;
  cue = cues[reason] || cues.塌腰;
  document.body.classList.toggle('vivid', vivid);
  document.body.classList.toggle('corner', corner);
  document.body.hidden = false;
  $('actions').hidden = preview;
  $('preview').hidden = !preview;
  document.querySelector('footer').hidden = preview;
  if (preview) {
    if (previewStart === undefined) {
      if (!s.reminder.previewReady) return meter(0, false);
      previewStart = performance.now();
      demo(previewStart);
    } else {
      const elapsed = (performance.now() - previewStart) / 1000;
      meter(elapsed - 4.5, elapsed >= 4.5);
    }
  } else {
    meter(s.recovery, s.holdingUpright || s.recovery > 0);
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
