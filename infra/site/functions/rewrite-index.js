// CloudFront Function (viewer-request).
// /            -> /index.html   (also covered by default_root_object)
// /projects/   -> /projects/index.html
// /projects    -> /projects/index.html
// /style.css   -> unchanged
function handler(event) {
  var request = event.request;
  var uri = request.uri;

  if (uri.endsWith('/')) {
    request.uri = uri + 'index.html';
  } else if (!uri.split('/').pop().includes('.')) {
    request.uri = uri + '/index.html';
  }

  return request;
}
