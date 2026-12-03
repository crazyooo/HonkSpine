const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('goose', {
  state: () => ipcRenderer.invoke('state'),
  action: (name, value) => ipcRenderer.invoke('action', name, value),
  sample: (frame) => ipcRenderer.send('sample', frame),
  observe: (callback) => {
    const listener = (_event, data) => callback(data);
    ipcRenderer.on('update', listener);
    return () => ipcRenderer.removeListener('update', listener);
  },
  events: (callback) => {
    const listener = (_event, data) => callback(data);
    ipcRenderer.on('effect', listener);
    return () => ipcRenderer.removeListener('effect', listener);
  },
  cursor: (callback) => {
    const listener = (_event, data) => callback(data);
    ipcRenderer.on('cursor', listener);
    return () => ipcRenderer.removeListener('cursor', listener);
  },
});
