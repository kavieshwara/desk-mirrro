(() => {
  const params = new URLSearchParams(location.search);
  const role = params.get('role');
  const roomParam = (params.get('room') || '').replace(/\D/g, '').slice(0, 6);
  const homeView = document.querySelector('#homeView');
  const receiverView = document.querySelector('#receiverView');
  const senderView = document.querySelector('#senderView');
  const roomsKey = 'mirror-desk-current-room';
  let channel;
  let peer;
  let localStream;
  let receiverReady = false;
  let offerSent = false;
  let pendingCandidates = [];

  const normalizeRoom = value => String(value || '').replace(/\D/g, '').slice(0, 6);
  const displayRoom = value => value ? `${value.slice(0, 3)} ${value.slice(3)}` : '———';
  const safeClose = () => { try { channel?.close(); } catch {} };
  const setStatus = (element, text, connected = false) => {
    if (!element) return;
    element.innerHTML = `<span class="pulse" style="background:${connected ? '#36b77a' : '#f0a54d'}"></span> ${text}`;
  };

  function relay(room, senderRole) {
    let closed = false;
    let cursor = 0;
    const listeners = new Set();
    const api = {
      onmessage: null,
      addEventListener(name, callback) { if (name === 'message') listeners.add(callback); },
      postMessage(message) {
        const { type, from, ...payload } = message || {};
        fetch(`/api/signal?room=${encodeURIComponent(room)}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ room, from: from || senderRole, type, payload }) })
          .then(response => { if (!response.ok) throw new Error('Room expired'); })
          .catch(error => { if (!closed) console.warn('Signaling error', error); });
      },
      close() { closed = true; clearInterval(timer); listeners.clear(); }
    };
    const poll = async () => {
      if (closed) return;
      try {
        const response = await fetch(`/api/signals?room=${encodeURIComponent(room)}&role=${senderRole}&after=${cursor}`, { cache: 'no-store' });
        if (!response.ok) return;
        const result = await response.json();
        for (const message of result.messages || []) {
          cursor = Math.max(cursor, Number(message.id) || cursor);
          const event = { data: { type: message.type, ...(message.payload || {}), from: senderRole === 'sender' ? 'receiver' : 'sender' } };
          api.onmessage?.(event);
          listeners.forEach(callback => callback(event));
        }
      } catch (error) { if (!closed) console.warn('Signaling poll failed', error); }
    };
    const timer = window.setInterval(poll, 250);
    poll();
    return api;
  }

  function startHome() {
    homeView.hidden = false;
    const receiverButton = document.querySelector('#receiverButton');
    const senderButton = document.querySelector('#senderButton');
    const sessionBar = document.querySelector('#sessionBar');
    const currentRoom = localStorage.getItem(roomsKey);
    if (currentRoom) {
      document.querySelector('#homeRoomCode').textContent = displayRoom(currentRoom);
      sessionBar.hidden = false;
    }
    fetch('/api/info').then(response => response.json()).then(info => {
      const display = document.querySelector('#lanAddress');
      const url = info.addresses?.[0] ? `http://${info.addresses[0]}:${info.port}/` : '';
      if (url) { display.textContent = url; display.href = url; display.hidden = false; }
      else display.textContent = 'No Wi-Fi/Ethernet IP found';
      document.querySelector('#copyAddressButton').disabled = !url;
      document.querySelector('#copyAddressButton').addEventListener('click', async event => {
        try { await navigator.clipboard.writeText(url); event.currentTarget.textContent = 'Copied'; }
        catch { event.currentTarget.textContent = url; }
        window.setTimeout(() => { event.currentTarget.textContent = 'Copy address'; }, 1400);
      });
    }).catch(() => { document.querySelector('#lanAddress').textContent = 'Start the desktop app to show its network address'; });

    receiverButton.addEventListener('click', async () => {
      const popup = window.open('about:blank', '_blank');
      try {
        const response = await fetch('/api/room', { method: 'POST' });
        if (!response.ok) throw new Error('Could not create a receiver room.');
        const { room } = await response.json();
        localStorage.setItem(roomsKey, room);
        const target = `/?role=receiver&room=${room}`;
        if (popup) popup.location = target;
        else location.href = target;
        document.querySelector('#homeRoomCode').textContent = displayRoom(room);
        sessionBar.hidden = false;
      } catch (error) {
        popup?.close();
        alert(error.message || 'Could not start the receiver.');
      }
    });
    senderButton.addEventListener('click', () => {
      const room = localStorage.getItem(roomsKey) || '';
      location.href = `/?role=sender${room ? `&room=${room}` : ''}`;
    });
    document.querySelector('#copyCodeButton').addEventListener('click', async event => {
      const code = localStorage.getItem(roomsKey) || '';
      if (!code) return;
      try { await navigator.clipboard.writeText(code); event.currentTarget.textContent = 'Copied'; }
      catch { event.currentTarget.textContent = code; }
      window.setTimeout(() => { event.currentTarget.textContent = 'Copy code'; }, 1400);
    });
    const helpPanel = document.querySelector('#helpPanel');
    document.querySelector('#helpButton').addEventListener('click', () => { helpPanel.hidden = !helpPanel.hidden; });
  }

  function newPeer() {
    peer = new RTCPeerConnection({ iceServers: [] });
    peer.onconnectionstatechange = () => {
      const state = peer?.connectionState;
      if (role === 'receiver') {
        setStatus(document.querySelector('#receiverStatus'), state === 'connected' ? 'Connected' : state === 'connecting' ? 'Connecting' : state === 'failed' ? 'Connection failed' : 'Waiting for sender', state === 'connected');
      } else {
        setStatus(document.querySelector('#senderStatus'), state === 'connected' ? 'Connected to Dell' : state === 'connecting' ? 'Connecting' : 'Waiting for receiver', state === 'connected');
      }
    };
    peer.onicecandidate = event => {
      if (event.candidate) channel?.postMessage({ type: 'candidate', candidate: event.candidate, from: role });
    };
    peer.oniceconnectionstatechange = () => {
      if (peer?.iceConnectionState === 'failed') setStatus(role === 'receiver' ? document.querySelector('#receiverStatus') : document.querySelector('#senderStatus'), 'No local network route found');
    };
    return peer;
  }

  async function addRemoteCandidate(candidate) {
    if (!peer || !candidate) return;
    if (!peer.remoteDescription) { pendingCandidates.push(candidate); return; }
    try { await peer.addIceCandidate(candidate); } catch (error) { console.warn('Could not add ICE candidate', error); }
  }

  async function flushCandidates() {
    const candidates = pendingCandidates;
    pendingCandidates = [];
    for (const candidate of candidates) await addRemoteCandidate(candidate);
  }

  function startReceiver() {
    receiverView.hidden = false;
    const room = roomParam;
    document.querySelector('#receiverCode').textContent = displayRoom(room);
    channel = relay(room, 'receiver');
    const remoteVideo = document.querySelector('#remoteVideo');
    const stage = document.querySelector('#receiverStage');
    const waiting = document.querySelector('#waitingCard');

    channel.onmessage = async event => {
      const message = event.data || {};
      if (message.type === 'offer') {
        if (!peer || peer.signalingState === 'closed') newPeer();
        await peer.setRemoteDescription(message.description);
        await flushCandidates();
        const answer = await peer.createAnswer();
        await peer.setLocalDescription(answer);
        channel.postMessage({ type: 'answer', description: peer.localDescription, from: 'receiver' });
        setStatus(document.querySelector('#receiverStatus'), 'Connecting to Mac');
      } else if (message.type === 'candidate' && message.from === 'sender') {
        await addRemoteCandidate(message.candidate);
      } else if (message.type === 'stop') {
        peer?.close(); peer = undefined;
        remoteVideo.srcObject = null;
        stage.classList.remove('connected');
        waiting.hidden = false;
        document.querySelector('#videoTools').hidden = true;
        document.querySelector('#receiverResolution').textContent = 'No screen shared';
        setStatus(document.querySelector('#receiverStatus'), 'Waiting for Mac');
      }
    };
    const signalReady = () => channel.postMessage({ type: 'receiver-ready', from: 'receiver' });
    signalReady();
    const readyRetry = window.setInterval(() => {
      if (peer?.connectionState !== 'connected') signalReady(); else clearInterval(readyRetry);
    }, 1000);
    window.setTimeout(() => clearInterval(readyRetry), 1800000);

    const receiverPc = newPeer();
    receiverPc.ontrack = event => {
      remoteVideo.srcObject = event.streams[0] || new MediaStream([event.track]);
      stage.classList.add('connected');
      waiting.hidden = true;
      document.querySelector('#videoTools').hidden = false;
      remoteVideo.play().catch(() => {});
      const updateSize = () => {
        const settings = event.track.getSettings();
        document.querySelector('#receiverResolution').textContent = settings.width && settings.height ? `${settings.width} × ${settings.height}` : 'Live screen';
      };
      event.track.addEventListener('unmute', updateSize, { once: true });
      updateSize();
    };
    document.querySelector('#fullscreenButton').addEventListener('click', () => remoteVideo.requestFullscreen?.() || stage.requestFullscreen?.());
    document.querySelector('#closeReceiverButton').addEventListener('click', () => {
      channel.postMessage({ type: 'receiver-leave', from: 'receiver' });
      window.close();
      window.setTimeout(() => { location.href = '/'; }, 250);
    });
  }

  function startSender() {
    senderView.hidden = false;
    const input = document.querySelector('#roomInput');
    input.value = displayRoom(roomParam || localStorage.getItem(roomsKey) || '');
    input.addEventListener('input', () => {
      const digits = normalizeRoom(input.value);
      const caret = input.selectionStart;
      input.value = displayRoom(digits);
      try { input.setSelectionRange(caret, caret); } catch {}
    });
    document.querySelector('#backButton').addEventListener('click', () => { safeClose(); location.href = '/'; });
    document.querySelector('#shareButton').addEventListener('click', beginShare);
    document.querySelector('#stopButton').addEventListener('click', stopShare);
  }

  async function beginShare() {
    const error = document.querySelector('#senderError');
    const room = normalizeRoom(document.querySelector('#roomInput').value);
    if (room.length !== 6) {
      error.textContent = 'Enter the six digit code shown on the Dell receiver.';
      error.hidden = false;
      return;
    }
    if (!navigator.mediaDevices?.getDisplayMedia || !window.RTCPeerConnection) {
      error.textContent = 'Screen sharing is unavailable here. Start Desk Mirrro from its Mac desktop app.';
      error.hidden = false;
      return;
    }
    error.hidden = true;
    try {
      localStream = await navigator.mediaDevices.getDisplayMedia({ video: { frameRate: { ideal: 30, max: 60 } }, audio: false });
    } catch (captureError) {
      error.textContent = captureError.name === 'NotAllowedError' ? 'Screen sharing was cancelled. Choose a screen in the macOS picker to continue.' : `Could not start screen sharing: ${captureError.message || captureError.name}`;
      error.hidden = false;
      return;
    }

    localStorage.setItem(roomsKey, room);
    safeClose();
    channel = relay(room, 'sender');
    const stream = localStream;
    document.querySelector('#localVideo').srcObject = stream;
    document.querySelector('#senderPreview').hidden = false;
    document.querySelector('#stopButton').hidden = false;
    document.querySelector('#shareButton').hidden = true;
    setStatus(document.querySelector('#senderStatus'), 'Sharing Mac screen', true);
    receiverReady = false;
    offerSent = false;
    newPeer();
    stream.getTracks().forEach(track => {
      peer.addTrack(track, stream);
      track.addEventListener('ended', stopShare, { once: true });
    });
    channel.onmessage = async event => {
      const message = event.data || {};
      if (message.type === 'receiver-ready') {
        receiverReady = true;
        if (!offerSent) await sendOffer();
      } else if (message.type === 'answer') {
        if (peer && !peer.remoteDescription) {
          await peer.setRemoteDescription(message.description);
          await flushCandidates();
        }
      } else if (message.type === 'candidate') {
        await addRemoteCandidate(message.candidate);
      } else if (message.type === 'receiver-leave') {
        setStatus(document.querySelector('#senderStatus'), 'Dell receiver closed');
      }
    };
  }

  async function sendOffer() {
    if (!peer || !receiverReady || offerSent || peer.signalingState !== 'stable') return;
    offerSent = true;
    try {
      const offer = await peer.createOffer();
      await peer.setLocalDescription(offer);
      channel.postMessage({ type: 'offer', description: peer.localDescription, from: 'sender' });
    } catch (error) {
      offerSent = false;
      document.querySelector('#senderError').textContent = `Could not prepare the connection: ${error.message}`;
      document.querySelector('#senderError').hidden = false;
    }
  }

  function stopShare() {
    if (channel) channel.postMessage({ type: 'stop', from: 'sender' });
    localStream?.getTracks().forEach(track => track.stop());
    localStream = undefined;
    peer?.close(); peer = undefined;
    safeClose(); channel = undefined;
    receiverReady = false; offerSent = false; pendingCandidates = [];
    document.querySelector('#localVideo').srcObject = null;
    document.querySelector('#senderPreview').hidden = true;
    document.querySelector('#stopButton').hidden = true;
    document.querySelector('#shareButton').hidden = false;
    setStatus(document.querySelector('#senderStatus'), 'Not sharing');
  }

  window.addEventListener('beforeunload', () => {
    if (role === 'sender' && localStream) channel?.postMessage({ type: 'stop', from: 'sender' });
    if (role === 'receiver') channel?.postMessage({ type: 'receiver-leave', from: 'receiver' });
    safeClose();
    peer?.close();
    localStream?.getTracks().forEach(track => track.stop());
  });

  if (role === 'receiver') startReceiver();
  else if (role === 'sender') startSender();
  else startHome();
})();
