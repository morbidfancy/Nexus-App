module.exports = function (api) {
  api.cache(true);
  return {
    // zustand's ESM middleware references import.meta, which breaks the web
    // bundle (classic script) unless Babel rewrites it.
    presets: [["babel-preset-expo", { unstable_transformImportMeta: true }]],
  };
};
