module.exports = {
  env: {
    es6: true,
    node: true,
  },
  parserOptions: {
    ecmaVersion: 2018,
  },
  extends: [
    "eslint:recommended",
    "google",
  ],
  rules: {
    "no-restricted-globals": ["error", "name", "length"],
    "prefer-arrow-callback": "error",
    "quotes": ["error", "double", { "allowTemplateLiterals": true }],
    "object-curly-spacing": ["error", "always"],
    "max-len": ["error", { "code": 120, "ignoreComments": true }],
    "indent": ["error", 2],
    "require-jsdoc": "off",
    "arrow-parens": "off",
  },
  overrides: [
    {
      files: ["**/*.spec.js"],
      env: {
        mocha: true,
      },
      rules: {},
    },
  ],
};
