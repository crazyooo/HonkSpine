export class ScenesStore {
  constructor(data = {}) {
    this.scenes = data.scenes ?? [];
    this.activeId = data.activeId ?? null;
  }
  get active() {
    return this.scenes.find((s) => s.id === this.activeId);
  }
  save({ id = null, name, views }) {
    const title = String(name ?? '').trim();
    if (!title || title.length > 32 || !views?.length || views.length > 2)
      throw Error('请完成校准，并填写 1 至 32 字工位名称。');
    const existing = id && this.scenes.find((s) => s.id === id);
    if (id && !existing) throw Error('找不到这个工位。');
    if (
      this.scenes.some(
        (s) =>
          s.id !== id &&
          s.name.toLocaleLowerCase() === title.toLocaleLowerCase()
      )
    )
      throw Error('已有同名工位，请换个名称。');
    const scene = {
      id: id || crypto.randomUUID(),
      name: title,
      views: structuredClone(views),
    };
    if (existing) this.scenes[this.scenes.indexOf(existing)] = scene;
    else this.scenes.push(scene);
    this.activeId = scene.id;
    return scene;
  }
  select(id) {
    if (id && !this.scenes.some((s) => s.id === id))
      throw Error('找不到这个工位。');
    this.activeId = id || null;
  }
}
