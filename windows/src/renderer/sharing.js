const api = window.goose;
const $ = (id) => document.getElementById(id);
const friends = $('friends');
const shareSheet = $('shareSheet');
const errorText = (e) => e.message.replace(/^Error invoking remote method.*?Error: /, '');
const note = (id, text, failed = false) => {
  $(id).textContent = text;
  $(id).classList.toggle('failed', failed);
};

let current;
let checking = 0;
let checkedCode = '';
let roomBusy = false;
let activePacket;
let preview = 0;

function settingsDraft() {
  return {
    server: $('server').value.trim(),
    nickname: $('nickname').value.trim(),
    online: $('online').checked,
    share: $('share').checked,
  };
}

function readSettings(settings) {
  $('online').checked = settings.online;
  $('share').checked = settings.share;
  $('nickname').value = settings.nickname;
  $('server').value = settings.server;
}

function roomControls() {
  const { settings, room } = current;
  const draft = settingsDraft();
  const changed = Object.entries(draft).some(([key, value]) => settings[key] !== value);
  const pendingServer = draft.server !== settings.server;
  const requiresSave = pendingServer || (changed && settings.online);
  const locked = requiresSave || roomBusy;
  $('networkTitle').textContent = requiresSave
    ? '联机设置 · 请保存改动'
    : settings.online
      ? '联机中 · ' + (settings.share ? '公开全服榜' : '仅好友房可见') + ' · 更改设置'
      : '你的联机身份';
  $('share').disabled = roomBusy;
  $('privacyNote').textContent = requiresSave
    ? '请先保存联机设置。关闭联机会停止后续同步，已发送的记录仍会保留。'
    : (settings.online ? '正在向 ' : '点击开启联机后，向 ') + settings.server +
      ' 同步昵称、成绩、状态和房间信息。' +
      (draft.share ? '成绩会出现在公开全服榜。' : '仅持有房码的人可查看。');
  if (requiresSave) $('manual').open = true;
  $('connect').textContent = !settings.online && draft.online
    ? '保存并开启联机'
    : settings.online && !draft.online
      ? '保存并关闭联机'
      : '保存联机设置';
  $('connect').disabled = roomBusy || !changed;
  $('activeRoom').hidden = !room || !settings.online || !!checkedCode;
  $('room').textContent = room;
  $('create').hidden = (!!room && settings.online) || !!$('roomCode').value.trim();
  $('create').textContent = !settings.online
    ? room ? '开启联机并返回 ' + room : '开启联机并创建好友房，复制邀请'
    : '创建好友房并复制邀请';
  $('create').disabled = locked;
  for (const id of ['copyInvite', 'copyCode', 'seeRoom', 'leave', 'roomCard'])
    $(id).disabled = locked;
  const same = checkedCode && checkedCode === room && settings.online;
  const swap = room && room !== checkedCode;
  $('join').textContent = same
    ? '查看房间榜'
    : !settings.online
      ? swap ? '开启联机并换房' : '开启联机并加入'
      : swap ? '确认换房' : '确认加入';
  $('join').disabled = locked || !checkedCode;
  $('joinLabel').textContent = checkedCode ? '好友房邀请' : '收到邀请了？';
  if (!checkedCode) return;
  note('joinHint', same
    ? '你已经在 ' + room + '。'
    : '口令 ' + checkedCode + (swap ? ' · 换房后你会离开 ' + room + '。' : ''));
}

async function inspectInvitation() {
  const n = ++checking;
  const value = $('roomCode').value.trim();
  checkedCode = '';
  note('joinHint', '');
  roomControls();
  if (!value) return;
  try {
    const result = await api.action('checkInvitation', value);
    if (n !== checking) return;
    if (result.error) return note('joinHint', result.error, true);
    checkedCode = result.code;
    roomControls();
  } catch (error) {
    if (n === checking) note('joinHint', errorText(error), true);
  }
}

function showFriends(invitation) {
  if (shareSheet.open) shareSheet.close();
  if (!friends.open) {
    readSettings(current.settings);
    $('network').open = !current.settings.online;
    $('manual').open = current.settings.online;
    $('roomCode').value = '';
    friends.showModal();
  }
  friends.scrollTop = 0;
  note('friendNote', current.onlineError || '', !!current.onlineError);
  if (invitation?.error) {
    note('invitationNote', invitation.error, true);
  } else if (invitation) {
    $('roomCode').value = invitation.url;
    const mismatch = invitation.server !== current.settings.server;
    note('invitationNote', mismatch
      ? '这条邀请来自其他服务器，已暂停加入。'
      : '朋友邀请你加入 ' + invitation.code + '，确认后才会入房。', mismatch);
  } else {
    note('invitationNote', '发一张邀请，看看谁先拿到「墨镜巡逻员」。');
  }
  void inspectInvitation();
}

export async function takeInvitation() {
  if (!current) return;
  const invitation = await api.action('takeInvitation');
  if (invitation) showFriends(invitation);
}

function showRoomBoard() {
  friends.close();
  if ($('board').value !== 'room') {
    $('board').value = 'room';
    $('board').dispatchEvent(new Event('change'));
  }
  document.querySelector('[data-tab="ranking"]').click();
  $('board').focus();
}

async function roomAction(command) {
  if (roomBusy) return;
  if (command === 'leave' && !window.confirm('确认退出好友房 ' + current.room + '？')) return;
  if (command === 'join' && current.settings.online && current.room === checkedCode) {
    showRoomBoard();
    return;
  }
  const input = $('roomCode').value.trim();
  const restore = command === 'create' && !current.settings.online && !!current.room;
  const enable = !current.settings.online && ['create', 'join'].includes(command);
  roomBusy = true;
  note('friendNote', '请稍候…');
  for (const id of ['nickname', 'server', 'online', 'roomCode']) $(id).disabled = true;
  roomControls();
  try {
    if (command === 'connect') {
      const saved = await api.action('onlineSettings', settingsDraft());
      readSettings(saved);
      $('network').open = !saved.online || !!saved.onlineError;
      note('friendNote', saved.onlineError || (saved.online
        ? '联机已开启，可以创建或加入好友房。'
        : '已关闭联机。'), !!saved.onlineError);
    } else {
      const code = enable
        ? await api.action(command === 'join' || restore ? 'enableAndJoin' : 'enableAndCreate',
          { ...settingsDraft(), input: restore ? current.room : input })
        : await api.action(command, input);
      if (enable) {
        readSettings(current.settings);
        $('network').open = false;
        $('manual').open = true;
      }
      // A newer invitation may have arrived while this request was running.
      if ($('roomCode').value.trim() !== input) return;
      $('roomCode').value = '';
      if (command === 'join') {
        if (friends.open) showRoomBoard();
        return;
      }
      if (command === 'create')
        note('friendNote', restore ? '已回到 ' + code + '。' :
          '已建好 ' + code + '，邀请已复制，发给朋友吧。');
      else {
        note('friendNote', '已退出好友房。');
        if ($('board').value === 'room') {
          $('board').value = 'local';
          $('board').dispatchEvent(new Event('change'));
        }
      }
    }
  } catch (error) {
    note('friendNote', errorText(error), true);
  } finally {
    roomBusy = false;
    for (const id of ['nickname', 'server', 'online', 'roomCode']) $(id).disabled = false;
    void inspectInvitation();
  }
}

async function showShare(kind) {
  const run = ++preview;
  const room = kind === 'room';
  if (friends.open) friends.close();
  activePacket = null;
  $('shareTitle').textContent = room ? '好友房邀请函' : '今日战报';
  $('shareIntro').textContent = room
    ? '发给搭子，扫码看房间。'
    : '复制图片，发群里约战。';
  $('sharePrivacy').textContent = room
    ? '海报包含房间口令。拿到它的人可以查看好友房并加入。'
    : '在本机生成。二维码只含日期与四项成绩，文字另附单机名次。没有昵称、房码或摄像头画面。';
  $('poster').hidden = true;
  $('posterWaiting').hidden = false;
  $('posterWaiting').textContent = '正在本机画海报…';
  for (const id of ['copyImage', 'saveImage', 'copyText']) $(id).disabled = true;
  note('shareNote', '');
  shareSheet.showModal();
  try {
    const card = await api.action('prepareShare', kind);
    if (run !== preview || !shareSheet.open) return;
    activePacket = card;
    $('copyText').disabled = false;
    const { drawPoster } = await import('../../assets/poster.js');
    // Render offscreen so that a slow previous request cannot overwrite a new card.
    const canvas = document.createElement('canvas');
    await drawPoster(canvas, card);
    if (run !== preview || !shareSheet.open) return;
    $('poster').getContext('2d').drawImage(canvas, 0, 0);
    $('poster').hidden = false;
    $('posterWaiting').hidden = true;
    $('copyImage').disabled = $('saveImage').disabled = false;
  } catch (error) {
    if (run !== preview) return;
    $('posterWaiting').textContent = activePacket
      ? '海报暂时不可用，可以先复制文字和链接。' : errorText(error);
  }
}

async function sendPacket(operation) {
  const card = activePacket;
  if (!card) return;
  $(operation).disabled = true;
  try {
    if (operation === 'copyText') {
      await api.action(operation, card.id);
    } else {
      const blob = await new Promise((resolve) => $('poster').toBlob(resolve, 'image/png'));
      if (!blob) throw Error('保存图片失败，请再试一次。');
      const bytes = new Uint8Array(await blob.arrayBuffer());
      if (card !== activePacket || !shareSheet.open) return;
      const done = await api.action(operation, { bytes, kind: card.kind });
      if (!done) return;
    }
    if (card === activePacket)
      note('shareNote', {
        copyImage: '图片已复制，粘贴到聊天框试试。',
        saveImage: '图片已保存。',
        copyText: '文字和链接已复制。',
      }[operation]);
  } catch (error) {
    if (card === activePacket) note('shareNote', errorText(error), true);
  } finally {
    if (card === activePacket) $(operation).disabled = false;
  }
}

export function renderSocial(state) {
  const initial = !current;
  const changed = initial || state.room !== current.room ||
    state.settings.server !== current.settings.server ||
    state.settings.online !== current.settings.online ||
    state.settings.share !== current.settings.share;
  current = state;
  if (initial) void takeInvitation();
  $('manageRoom').textContent = state.settings.online && state.room
    ? '邀朋友 · ' + state.room : '联机与好友房';
  if (changed && friends.open) void inspectInvitation();
}

for (const id of ['friendsOpen', 'manageRoom']) $(id).onclick = () => showFriends();
$('friendsClose').onclick = () => friends.close();
$('shareClose').onclick = () => shareSheet.close();
$('seeRoom').onclick = showRoomBoard;
$('roomCode').oninput = inspectInvitation;
$('roomCode').onkeydown = (event) => {
  if (event.key === 'Enter' && !event.isComposing && !event.shiftKey && !$('join').disabled) {
    event.preventDefault();
    $('join').click();
  }
};
for (const id of ['nickname', 'online', 'share'])
  $(id).oninput = roomControls;
$('server').oninput = () => {
  if ($('server').value.trim() !== current.settings.server) $('share').checked = false;
  roomControls();
};
for (const id of ['connect', 'create', 'join', 'leave'])
  $(id).onclick = () => roomAction(id);
for (const id of ['copyInvite', 'copyCode']) {
  $(id).onclick = async () => {
    try {
      await api.action(id);
      note('friendNote', id === 'copyCode' ? '口令已复制。' : '邀请文字和链接已复制。');
    } catch (error) {
      note('friendNote', errorText(error), true);
    }
  };
}
$('report').onclick = () => showShare('report');
$('roomCard').onclick = () => showShare('room');
for (const id of ['copyImage', 'saveImage', 'copyText'])
  $(id).onclick = () => sendPacket(id);
