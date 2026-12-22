"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { atomicWriteJson } = require("./config");

const SECRET_KEYS = ["modelApiKey", "mineruApiKey", "paddleApiKey"];

function canUseSafeStorage(safeStorage) {
  try {
    return Boolean(safeStorage && typeof safeStorage.isEncryptionAvailable === "function" && safeStorage.isEncryptionAvailable());
  } catch {
    return false;
  }
}

function encodeSecret(value, safeStorage) {
  const text = String(value || "");
  if (!text) return null;
  if (canUseSafeStorage(safeStorage)) {
    const encrypted = safeStorage.encryptString(text);
    return { enc: "safeStorage", data: Buffer.from(encrypted).toString("base64") };
  }
  return { enc: "plain-0600", data: Buffer.from(text, "utf8").toString("base64") };
}

function decodeSecret(entry, safeStorage) {
  if (!entry || typeof entry !== "object" || !entry.data) return "";
  try {
    const buf = Buffer.from(String(entry.data), "base64");
    if (entry.enc === "safeStorage") {
      if (!canUseSafeStorage(safeStorage)) return "";
      return safeStorage.decryptString(buf);
    }
    return buf.toString("utf8");
  } catch {
    return "";
  }
}

function loadSecrets(userDataDir, safeStorage = null) {
  const filePath = path.join(userDataDir, "secrets.json");
  const out = { modelApiKey: "", mineruApiKey: "", paddleApiKey: "" };
  try {
    const raw = fs.readFileSync(filePath, "utf8");
    const doc = JSON.parse(raw);
    if (!doc || typeof doc !== "object") return out;
    for (const key of SECRET_KEYS) {
      out[key] = decodeSecret(doc[key], safeStorage);
    }
    return out;
  } catch {
    return out;
  }
}

function saveSecrets(userDataDir, patch, safeStorage = null) {
  const current = loadSecrets(userDataDir, safeStorage);
  const next = { ...current };
  for (const key of SECRET_KEYS) {
    if (!Object.prototype.hasOwnProperty.call(patch, key)) continue;
    const val = patch[key];
    if (val === undefined) continue;
    next[key] = val === null ? "" : String(val).trim();
  }

  const stored = {};
  for (const key of SECRET_KEYS) {
    const encoded = encodeSecret(next[key], safeStorage);
    if (encoded) stored[key] = encoded;
  }
  const filePath = path.join(userDataDir, "secrets.json");
  atomicWriteJson(filePath, stored, 0o600);
  if (process.platform !== "win32") {
    try {
      fs.chmodSync(filePath, 0o600);
    } catch {
      // ignore chmod errors on virtual fs
    }
  }
  return next;
}

function maskStatus(secrets) {
  return {
    hasModelApiKey: Boolean(secrets.modelApiKey),
    hasMineruApiKey: Boolean(secrets.mineruApiKey),
    hasPaddleApiKey: Boolean(secrets.paddleApiKey),
  };
}

function buildSecretEnv(secrets, modelApi = "openai-completions") {
  const env = {};
  if (secrets.modelApiKey) {
    env.BOOKS_MODEL_API_KEY = secrets.modelApiKey;
    if (modelApi === "anthropic-messages") {
      env.ANTHROPIC_API_KEY = secrets.modelApiKey;
    } else {
      env.OPENAI_API_KEY = secrets.modelApiKey;
    }
  }
  if (secrets.mineruApiKey) {
    env.MINERU_API_KEY = secrets.mineruApiKey;
  }
  if (secrets.paddleApiKey) {
    env.PADDLE_API_KEY = secrets.paddleApiKey;
  }
  return env;
}

module.exports = {
  SECRET_KEYS,
  buildSecretEnv,
  loadSecrets,
  maskStatus,
  saveSecrets,
};
