export const STATIC_FILES = [
  'about.html',
  'admin.html',
  'consult.html',
  'doctor-adarsh.html',
  'doctor-ameen.html',
  'doctor-ramya.html',
  'doctor-raniya.html',
  'doctor-salim.html',
  'doctor-sheji.html',
  'doctor-sripriya.html',
  'index.html',
  'offline.html',
  'online-consultation.html',
  'privacy.html',
  'product-detail.html',
  'products.html',
  'reset-password.html',
  'doctor-profile.css',
  'manifest.webmanifest',
  'pwa-install.js',
  'service-worker.js',
  'supabase.js',
  'robots.txt',
  'sitemap.xml',
  'doctor-adarsh.jpg',
  'doctor-ameen.jpg',
  'doctor-salim.jpg',
  'doctor-sheji.jpg',
  'doctor-sripriya.jpg',
  'generated-image-f3f7a70a850c.png',
  'logo.png',
  'pwa-icon-192.png',
  'pwa-icon-512.png',
  'spine-cutout.png',
  'assets/akshangam-coconut-oil-market-v1.png',
  'assets/ayurvedic-oil-editorial-v1.png',
  'assets/chikkamarda-thailam-market-v1.png',
  'assets/durva-thailam-market-v1.png',
  'assets/navigation.js',
  'assets/premium.css'
];

export const STATIC_PATHS = new Map(
  STATIC_FILES.flatMap(file => {
    const path = `/${file}`;
    if (!file.endsWith('.html')) return [[path, path]];
    const cleanPath = path.slice(0, -'.html'.length);
    return [[path, path], [cleanPath, path]];
  })
);
