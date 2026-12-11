importScripts(
  'https://www.gstatic.com/firebasejs/13.0.0/firebase-app-compat.js',
);
importScripts(
  'https://www.gstatic.com/firebasejs/13.0.0/firebase-messaging-compat.js',
);

firebase.initializeApp({
  apiKey: 'AIzaSyAeVJpyDjaCcBeLbY1xY1j1IRB0DdBw4V8',
  appId: '1:690158846394:web:f534af1910139d09069d83',
  messagingSenderId: '690158846394',
  projectId: 'ourly-fefb7',
  authDomain: 'ourly-fefb7.firebaseapp.com',
  storageBucket: 'ourly-fefb7.firebasestorage.app',
  measurementId: 'G-Q3P8WYL79F',
});

const messaging = firebase.messaging();

messaging.onBackgroundMessage((payload) => {
  if (payload.notification) return;

  const title = payload.data?.title || 'Ourly';
  const body = payload.data?.body || 'You have a new update';
  return self.registration.showNotification(title, {
    body,
    icon: '/icons/Icon-192.png',
    data: payload.data || {},
  });
});
