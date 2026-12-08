const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const output = path.resolve(root, 'dist');

async function build() {
  const { STATIC_FILES } = await import('../src/static-assets.mjs');
  if (output !== path.join(root, 'dist')) throw new Error('Unexpected static output path');

  if (fs.existsSync(output) && fs.lstatSync(output).isSymbolicLink()) {
    throw new Error('Static output directory must not be a symbolic link');
  }
  fs.rmSync(output, { recursive: true, force: true });

  for (const file of STATIC_FILES) {
    if (file.split(/[\\/]/).some(part => !part || part.startsWith('.'))) {
      throw new Error(`Unsafe static allowlist entry: ${file}`);
    }
    const source = path.resolve(root, file);
    if (!source.startsWith(`${root}${path.sep}`) || !fs.lstatSync(source).isFile()) {
      throw new Error(`Allowlisted static file is missing or not a regular file: ${file}`);
    }
    const destination = path.join(output, file);
    fs.mkdirSync(path.dirname(destination), { recursive: true });
    fs.copyFileSync(source, destination);
  }

  const copied = [];
  function collect(directory, prefix = '') {
    for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
      const relative = path.posix.join(prefix, entry.name);
      if (entry.isDirectory()) collect(path.join(directory, entry.name), relative);
      else copied.push(relative);
    }
  }
  collect(output);
  if (copied.length !== STATIC_FILES.length || copied.some(file => !STATIC_FILES.includes(file))) {
    throw new Error('Static build output does not match the explicit allowlist');
  }
  console.log(`Built ${copied.length} allowlisted static assets into dist/.`);
}

build().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
