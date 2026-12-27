function handler(event) {
    var response = event.response;
    response.headers['content-disposition'] = { value: 'attachment' };
    return response;
}
