// Three functions in one: what publishes the keys of an issuer of tokens, what the routes call, and what calls the API.
import crypto from "node:crypto";
import http2 from "node:http2";

const key = crypto.createPrivateKey(process.env.KEY);
const reply = (body) => ({ statusCode: 200, headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });

export async function handler(event) {
  if (event.wait) return ready(event.wait);
  if (!event.requestContext) return prove(event);

  const issuer = `https://${event.requestContext.domainName}/${event.requestContext.stage}`;
  if (event.path === "/.well-known/openid-configuration") {
    return reply({ issuer, jwks_uri: `${issuer}/keys`, id_token_signing_alg_values_supported: ["RS256"], response_types_supported: ["id_token"], subject_types_supported: ["public"] });
  }
  if (event.path === "/keys") {
    return reply({ keys: [{ ...crypto.createPublicKey(key).export({ format: "jwk" }), kid: "proof", alg: "RS256", use: "sig" }] });
  }
  return reply({ id: crypto.randomUUID(), path: event.path, headers: event.headers, claims: event.requestContext.authorizer?.claims });
}

export const stream = globalThis.awslambda?.streamifyResponse(async (event, output) => {
  const body = awslambda.HttpResponseStream.from(output, { statusCode: 200, headers: { "Content-Type": "text/plain" } });
  for (const part of ["one", "two", "three"]) {
    body.write(part);
    await new Promise((done) => setTimeout(done, 200));
  }
  body.end();
});

// Three answers in a row, as not every node of AWS has a new stage at the same time.
async function ready(issuer) {
  for (let left = 90, answers = 0; left > 0; left--) {
    const status = await fetch(`${issuer}/.well-known/openid-configuration`).then((got) => got.status, () => 0);
    answers = status === 200 ? answers + 1 : 0;
    if (answers === 3) return { issuer };
    await new Promise((done) => setTimeout(done, 2000));
  }
  throw new Error(`no discovery document at ${issuer}`);
}

function token(issuer, claims) {
  const now = Math.floor(Date.now() / 1000);
  const text = [{ alg: "RS256", typ: "JWT", kid: "proof" }, { iss: issuer, aud: "proof", iat: now, exp: now + 600, scope: "proof/read", ...claims }]
    .map((part) => Buffer.from(JSON.stringify(part)).toString("base64url"))
    .join(".");
  return `${text}.${crypto.sign("RSA-SHA256", Buffer.from(text), key).toString("base64url")}`;
}

// The certificate of the domain is of the test itself, so nobody signed it.
function open({ connect, host }) {
  const session = http2.connect(`https://${connect}`, { servername: host, rejectUnauthorized: false });
  session.on("error", () => {});
  return session;
}

function ask(session, { host, base }, method, path, headers = {}, body) {
  return new Promise((done) => {
    const request = session.request({ ":method": method, ":path": base + path, ":authority": host, ...headers });
    const got = { status: 0, headers: {}, text: "" };
    request.setTimeout(20000, () => request.close());
    request.on("response", ({ ":status": status, ...rest }) => Object.assign(got, { status, headers: rest }));
    request.on("data", (chunk) => (got.text += chunk));
    request.on("error", (error) => (got.text += error.message));
    request.on("close", () => {
      try {
        got.json = JSON.parse(got.text);
      } catch {}
      done(got);
    });
    request.end(body);
  });
}

async function prove(input) {
  const pause = () => new Promise((done) => setTimeout(done, 2000));
  let session = open(input);
  // AWS may end a connection between two requests. Right after a deployment, a part of API Gateway may still not know the
  // domain and answer 403 by itself, so a 403 of its own is asked again. One that is of the API stays.
  const call = async (...args) => {
    for (let left = 10; ; left--) {
      if (session.closed || session.destroyed) session = open(input);
      const got = await ask(session, input, ...args);
      if (got.headers["x-amzn-errortype"] !== "ForbiddenException" || left === 0) return got;
      session.close();
      await pause();
    }
  };

  // A new deployment and a new domain take some seconds to answer.
  for (let left = 45; left > 0 && (await call("GET", "/page")).status !== 200; left--) {
    await pause();
    session.close();
    session = open(input);
  }

  const [ana, bia] = ["ana", 'bia "b"'].map((sub) => ({ authorization: `Bearer ${token(input.issuer, { sub, level: 7, groups: ["a", "b"] })}` }));
  const [shop, other] = ["https://shop.example.com", "https://admin.example.com"];
  const allowed = (answer) => answer.headers["access-control-allow-origin"];
  const results = [];
  const check = (name, ok, got) => results.push({ name, ok: Boolean(ok), ...(ok ? {} : { got: { status: got.status, headers: got.headers, text: got.text.slice(0, 600) } }) });
  let got;

  // The origin of a page, over HTTP/2, where the name of the header comes in lower case.
  got = await call("GET", "/page", { origin: other });
  check("fixed answer names the second origin", got.status === 200 && allowed(got) === other, got);
  got = await call("GET", "/page", { origin: "https://evil.example.com" });
  check("fixed answer does not name another origin", allowed(got) === shop, got);
  got = await call("OPTIONS", "/me", { origin: other, "access-control-request-method": "GET" });
  check("preflight names the second origin", got.status === 200 && allowed(got) === other, got);
  got = await call("GET", "/me", { origin: other });
  check("no token: 401 that the page can read", got.status === 401 && allowed(got) === other, got);

  // Tokens.
  got = await call("GET", "/me", ana);
  check("claims reach the function with their types", got.json?.claims?.sub === "ana" && got.json.claims.level === 7 && got.json.claims.groups?.length === 2, got);
  got = await call("GET", "/me", { authorization: `Bearer ${token(input.issuer, { sub: "ana", aud: "other" })}` });
  check("token of another audience: 401", got.status === 401, got);
  got = await call("GET", "/me", { authorization: `Bearer ${token(input.issuer, { sub: "ana", scope: "other" })}` });
  check("token without the scope: 403", got.status === 403, got);

  // A destination on the internet, and what a mapping of a header finds.
  got = await call("GET", "/through/a%20b", { ...bia, "x-tenant": "acme" });
  const sent = Object.fromEntries(Object.entries(got.json?.headers ?? {}).map(([name, value]) => [name.toLowerCase(), value]));
  check("a header in lower case is found by a mapping", sent["x-forwarded-tenant"] === "acme", got);
  check("a claim in a header comes as JSON", sent["x-user"] === JSON.stringify('bia "b"'), got);
  check("the path reaches the destination", got.json?.path?.endsWith("/echo/a b") || got.json?.path?.endsWith("/echo/a%20b"), got);

  // A queue with no code in the middle: what goes in must come out.
  const text = "$1 $input.body #set($x = 1) \\ back \\n 'one' \"two\" </script> é 漢 \t";
  got = await call("POST", "/messages?delay=0", { ...bia, "content-type": "application/json", "x-tenant": 'ac"me' }, JSON.stringify({ text, attributes: { kind: { DataType: "String", StringValue: "proof" } } }));
  check("the queue takes the message", got.status === 200 && got.json?.MessageId, got);
  got = await call("GET", "/messages", bia);
  const message = got.json?.Messages?.[0];
  check("the message comes back intact", message?.Body === `$5|ac"me|bia "b"|${text}`, got);
  check("the attribute comes back", message?.MessageAttributes?.kind?.StringValue === "proof", got);
  got = await call("DELETE", `/messages?receipt=${encodeURIComponent(message?.ReceiptHandle ?? "none")}`, bia);
  check("the message is deleted", got.status === 200, got);
  got = await call("DELETE", "/messages?receipt=none", { ...bia, origin: other });
  check("an error of the queue: 400 with no detail", got.status === 400 && got.json?.message === "Bad Request" && allowed(got) === other, got);
  got = await call("POST", "/messages?delay=0", { ...bia, "content-type": "text/plain" }, "{}");
  check("another content type: 415", got.status === 415, got);
  got = await call("POST", "/template", { ...bia, "content-type": "application/json" }, "a=1&b=2");
  check("a template of the caller", got.status === 200, got);

  // Clients.
  got = await call("GET", "/keyed");
  check("no key: 403", got.status === 403, got);
  for (let left = 45; left > 0 && (got = await call("GET", "/keyed", { "x-api-key": input.api_key })).status !== 200; left--) await pause();
  check("the key of the client", got.status === 200, got);

  // What stays in the cache, and for whom.
  const id = async (path, headers) => (await call("GET", path, headers)).json?.id;
  // The cache of a route takes a while to start, so two answers are asked until one repeats. Only then does another
  // caller ask: before, it would get an answer of its own anyway.
  const twice = async (path, headers) => {
    let pair;
    for (let left = 15; left > 0; left--) {
      pair = [await id(path, headers), await id(path, headers)];
      if (pair[0] && pair[0] === pair[1]) break;
      await pause();
    }
    return pair;
  };
  const [public1, public2] = await twice("/cached");
  const [ana1, ana2] = await twice("/mine", ana);
  const bia1 = await id("/mine", bia);
  check("the answer comes from the cache", public1 && public1 === public2, { text: `${public1} ${public2}` });
  check("the answer of a caller comes from the cache", ana1 && ana1 === ana2, { text: `${ana1} ${ana2}` });
  check("a caller never gets the answer of another", bia1 && bia1 !== ana1 && bia1 !== ana2, { text: `${ana1} ${ana2} ${bia1}` });

  got = await call("GET", "/stream");
  check("the answer in parts", got.status === 200 && got.text === "onetwothree", got);
  got = await call("GET", "/page/not/there");
  check("$default below a route", got.status === 200 && got.json?.path?.endsWith("/page/not/there"), got);
  got = await call("PUT", "/page");
  check("$default for another method", got.status === 200 && got.json?.path?.endsWith("/page"), got);

  session.close();
  return { failed: results.filter((result) => !result.ok), passed: results.filter((result) => result.ok).map((result) => result.name) };
}
