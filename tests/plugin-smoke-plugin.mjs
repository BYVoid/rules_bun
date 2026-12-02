export default {
  name: 'build-plugin-smoke',
  setup(build) {
    build.onResolve({ filter: /^fixture:build-plugin-smoke$/ }, () => ({
      path: 'value',
      namespace: 'plugin-smoke',
    }));
    build.onLoad({ filter: /.*/, namespace: 'plugin-smoke' }, () => ({
      contents: "export const value = 'plugin-ok';",
      loader: 'js',
    }));
  },
};
