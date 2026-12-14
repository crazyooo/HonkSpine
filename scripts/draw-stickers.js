// Artwork for the six shareable transparent PNGs. Run via render-social.py.
// Reuse the mascot's vector paths at full resolution and pose the eyes by hand.
async ({avatar,bird,labels}) => {
  const ink = '#142e29', gold = '#ffbd40', red = '#ff6149', mint = '#64edaf';
  const moods = [
    [avatar, -.08, 432, red], [avatar, .24, 388, gold],
    [bird, -.07, 412, mint], [avatar, -.09, 397, '#ffa4c0'],
    [avatar, -.24, 380, '#8fe1ff'], [bird, -.19, 398, gold]
  ];
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 512;
  const g = canvas.getContext('2d');
  g.lineCap = 'round';
  g.lineJoin = 'round';
  function letters(txt, x, y, size, fill, tilt, max = 440) {
    g.save();
    g.translate(x,y);
    g.rotate(tilt);
    g.transform(1,0,-.1,1,0,0);
    g.font = '900 ' + size + 'px "Honk Heavy","Arial Black","PingFang SC",sans-serif';
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    for (const [width,color,dy] of [[34,'white',5],[27,'white',0],[18,ink,6],[14,ink,0]]) {
      g.strokeStyle = color;
      g.lineWidth = width;
      g.strokeText(txt, 0, dy, max);
    }
    g.fillStyle = fill;
    g.fillText(txt,0,0,max);
    g.restore();
  }
  function burst(x,y,r,fill,angle=0,heart=false) {
    g.save();
    g.translate(x,y);
    g.rotate(angle);
    g.scale(r/40,r/40);
    const d = new Path2D(heart
      ? 'M0 32 C-84 -11 -26 -68 0 -30 C32 -66 80 -8 0 32Z'
      : 'M0 -44Q6 -4 40 0Q4 7 0 45Q-5 7 -40 0Q-4 -5 0 -44Z');
    g.strokeStyle = 'white'; g.lineWidth = 24; g.stroke(d);
    g.strokeStyle = ink; g.lineWidth = 10; g.stroke(d);
    g.fillStyle = fill; g.fill(d);
    g.restore();
  }
  const imgs = {};
  await document.fonts.load('900 95px "Honk Heavy"',Object.values(labels).join(''));
  for (const [i,[key,label]] of Object.entries(labels).entries()) {
    g.clearRect(0,0,512,512);
    const [art,angle,width,fill] = moods[i];
    const svg = new DOMParser().parseFromString(art,'image/svg+xml').documentElement;
    svg.setAttribute('width', 1024);
    svg.setAttribute('height', art===bird ? 1024 : 896);
    const eyes = svg.querySelector('#eyes'), brows = svg.querySelector('#brows');
    if (i === 0) {
      svg.querySelector('#pupils > g').setAttribute('fill','#bf2112');
      brows.setAttribute('transform','translate(0 11)');
    } else if (i === 1) {
      brows.remove();
      svg.querySelector('#pupils').setAttribute('transform','translate(13 -12)');
    } else if (i === 2) {
      brows.remove();
      eyes.outerHTML = '<g fill="#142e29"><path d="m185 142 222 6 -5 26 -12 -1q-3 67-49 63t-48-60l-15-1q-2 57-40 53t-44-62l-10 -2z"/><path stroke="white" stroke-width="9" d="m212 186 12-14m0 31 22-28m66 13 14-14m0 29 26-28"/></g>';
    } else if (i === 3 || i === 4) {
      brows.remove();
      eyes.outerHTML = i===3
        ? '<path stroke-width="16" fill="none" d="M212 179q25-51 57 0m34 6q34-58 69-1"/>'
        : '<path stroke-width="14" fill="none" d="M212 163q25 33 57 2m34 6q34 36 69-1"/>';
    }
    const source = URL.createObjectURL(new Blob([new XMLSerializer().serializeToString(svg)],{type:'image/svg+xml'}));
    const image = new Image();
    image.src = source;
    await image.decode();
    URL.revokeObjectURL(source);
    const height = art===bird ? width : width * .875;
    g.save();
    g.translate(i===5 ? 229: 249, art===bird ? 214: 226);
    g.rotate(angle);
    for (let j=0;j<28;j++) {
      const a=j*Math.PI/14;
      g.drawImage(image, -width/2+12*Math.sin(a),-height/2+12*Math.cos(a),width,height);
    }
    g.globalCompositeOperation = 'source-in';
    g.fillStyle = 'white';
    g.fillRect(-400,-400,800,800);
    g.globalCompositeOperation = 'source-over';
    g.drawImage(image,-width/2,-height/2,width,height);
    g.restore();
    if (i===0) { letters('!!',420,90,105,red,.17,120); burst(71,152,27,gold); }
    if (i===1) { letters('?',388,85,125,gold,.24,128); burst(82,218,27,mint); }
    if (i===2 || i===5) {
      burst(103,83,36,gold);
      burst(434,129,29,mint,.32);
      burst(72,302,21,mint,.1);
    }
    if (i===3) { burst(91,124,38,'#ff6386',-.17,true); burst(412,85,41,'#ff6386',.2,true); }
    if (i===4) { letters('z',333,92,69,'#8fe1ff',-.17,80); letters('Z',416,66,74,'#8fe1ff',.1,90); }
    if (i===5) {
      const speed = new Path2D('M354 180h99M404 218h68M441 254h28');
      g.strokeStyle='white';g.lineWidth=25;g.stroke(speed);
      g.strokeStyle=ink;g.lineWidth=12;g.stroke(speed);
    }
    letters(label, 250, 427, 91, i===0?'#ff8860':fill, -.052);
    imgs[key] = canvas.toDataURL();
  }
  return imgs;
}
