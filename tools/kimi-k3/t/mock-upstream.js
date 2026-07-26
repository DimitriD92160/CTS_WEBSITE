// Mock CLIProxyAPI: echoes the request body it received so the test can assert
// exactly what the bridge forwarded.
const http = require('http');
http.createServer((req, res) => {
  const chunks = [];
  req.on('data', (c) => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks).toString('utf8');
    const payload = JSON.stringify({ received_path: req.url, received_body: JSON.parse(body || '{}') });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(payload) });
    res.end(payload);
  });
}).listen(9911, '127.0.0.1', () => console.log('mock upstream on 9911'));
