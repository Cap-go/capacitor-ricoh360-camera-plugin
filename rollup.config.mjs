export default {
  input: 'dist/esm/index.js',
  output: [
    {
      file: 'dist/plugin.js',
      format: 'iife',
      name: 'capacitorRicoh360Camera',
      globals: {
        '@capacitor/core': 'capacitorExports',
      },
      plugins: [
        {
          name: 'lazy-native-surface-global',
          renderDynamicImport({ targetModuleId }) {
            if (targetModuleId === '@capgo/capacitor-native-surface') {
              return { left: 'Promise.resolve(globalThis.capacitorNativeSurface ?? import(', right: '))' };
            }
          },
        },
      ],
      sourcemap: true,
      inlineDynamicImports: true,
    },
    {
      file: 'dist/plugin.cjs.js',
      format: 'cjs',
      sourcemap: true,
      inlineDynamicImports: true,
    },
  ],
  external: ['@capacitor/core', '@capgo/capacitor-native-surface'],
};
