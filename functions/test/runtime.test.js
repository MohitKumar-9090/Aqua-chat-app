const { test } = require("node:test");
const assert = require("node:assert/strict");

test("notification and cleanup handlers load without a live Firebase project", () => {
  process.env.GCLOUD_PROJECT = "demo-aqua";
  process.env.FIREBASE_CONFIG = JSON.stringify({ projectId: "demo-aqua", databaseURL: "https://demo-aqua.firebaseio.com" });
  const handlers = require("../index.js");
  assert.ok(Object.keys(handlers).length >= 3);
  for (const handler of Object.values(handlers)) assert.equal(typeof handler, "function");
});
