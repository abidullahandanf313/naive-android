const express = require('express');
const mountAuth = require('../../auth');

const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '32kb' }));
mountAuth(app);

module.exports = app;
