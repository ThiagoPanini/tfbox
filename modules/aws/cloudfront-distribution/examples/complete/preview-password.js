import cf from 'cloudfront';

var passwords = cf.kvs();

async function handler(event) {
    var request = event.request;
    var header = request.headers.authorization;
    if (header) {
        var known = await passwords.exists(header.value);
        if (known) return request;
    }
    return { statusCode: 401, headers: { 'www-authenticate': { value: 'Basic realm="preview"' } } };
}
