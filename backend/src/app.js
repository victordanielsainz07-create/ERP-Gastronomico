/**
 * Configuración de la aplicación Express (sin levantar el servidor).
 * Separar app.js de server.js permite importar la app en las pruebas con supertest.
 */
const path = require('path');
const fs = require('fs');
const express = require('express');
const helmet = require('helmet');
const cors = require('cors');
const morgan = require('morgan');
const env = require('./config/env');
const routes = require('./routes');
const { errorHandler, notFoundHandler } = require('./middlewares/error.middleware');

const app = express();

// --- Seguridad y utilidades ---
app.disable('x-powered-by');
// La app vive detrás de un proxy (Vercel/Render, o Nginx de Elastic Beanstalk): sin esto el rate-limit
// vería una sola IP para todos. Con balanceador de carga de Elastic Beanstalk hay 2 saltos: TRUST_PROXY=2.
app.set('trust proxy', env.trustProxy);
// Cabeceras HTTP seguras. La CSP permite la API de Supabase (tiempo real) y no fuerza HTTPS,
// porque la URL por defecto de Elastic Beanstalk es HTTP.
app.use(
  helmet({
    contentSecurityPolicy: {
      useDefaults: true,
      directives: {
        'connect-src': ["'self'", 'https://*.supabase.co', 'wss://*.supabase.co'],
        'img-src': ["'self'", 'data:', 'blob:'],
        'upgrade-insecure-requests': null,
      },
    },
  }),
);
app.use(cors({ origin: env.corsOrigin, credentials: true }));
app.use(express.json({ limit: '100kb' })); // limita el tamaño del body
if (!env.isTest) app.use(morgan(env.isProd ? 'combined' : 'dev'));

// --- Rutas de la API ---
app.use('/api', routes);

// --- Frontend React (opcional) ---
// En Elastic Beanstalk el paquete incluye el build de Vite en backend/public: la misma app sirve
// la SPA y la API bajo una sola URL. En Vercel/local la carpeta no existe y solo se sirve la API.
const carpetaFrontend = process.env.FRONTEND_DIR || path.join(__dirname, '..', 'public');
const indexHtml = path.join(carpetaFrontend, 'index.html');
if (fs.existsSync(indexHtml)) {
  app.use(
    express.static(carpetaFrontend, {
      index: false,
      setHeaders: (res, archivo) => {
        if (archivo.includes(`${path.sep}assets${path.sep}`)) {
          res.setHeader('Cache-Control', 'public, max-age=31536000, immutable'); // nombres con hash
        } else {
          res.setHeader('Cache-Control', 'no-cache'); // sw.js, favicon: se revisan en cada visita
        }
      },
    }),
  );
  // React Router: cualquier ruta que no sea /api devuelve index.html
  app.get(/^\/(?!api(\/|$)).*/, (_req, res) => {
    res.setHeader('Cache-Control', 'no-cache');
    res.sendFile(indexHtml);
  });
} else {
  app.get('/', (_req, res) => res.json({ ok: true, mensaje: 'ERP Gastronómico API — ver /api/health' }));
}

// --- Manejo de errores (SIEMPRE al final) ---
app.use(notFoundHandler);
app.use(errorHandler);

module.exports = app;
