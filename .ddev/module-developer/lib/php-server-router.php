<?php

/**
 * @file
 * Router for PHP's built-in server: a build's web root under /<web root>/. #ddev-generated
 *
 * Usage, from the build root:
 *   MODULE_DEVELOPER_SERVER_WEB_ROOT=web php -S 0.0.0.0:<port> -t <build root> <this file>
 *
 * Drupal GitLab CI's phpunit jobs serve the project with Apache at
 * http://localhost/$_WEB_ROOT (the image's document root gets a link to
 * $CI_PROJECT_DIR/$_WEB_ROOT), so Drupal's base path there is /<web root>/.
 * This does the same for a variant build: the server's document root is the
 * build root, /<web root> is redirected to /<web root>/ (as Apache does for a
 * directory), requests outside it get a 404, existing files are
 * served (and .php files run) by the server itself, and everything else goes
 * to the front controller, as core's .ht.router.php does at the root.
 */

if (PHP_SAPI !== 'cli-server') {
  header($_SERVER['SERVER_PROTOCOL'] . ' 403 Forbidden');
  exit;
}

$web = trim((string) getenv('MODULE_DEVELOPER_SERVER_WEB_ROOT'), '/');
$prefix = $web === '' ? '' : '/' . $web;
$docroot = rtrim($_SERVER['DOCUMENT_ROOT'], '/') . $prefix;

$path = (string) parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
// /<web root> is a directory to Apache, which redirects it to
// /<web root>/ (DirectorySlash). Drupal would otherwise see a base path of
// "" there.
if ($prefix !== '' && $path === $prefix) {
  $query = parse_url($_SERVER['REQUEST_URI'], PHP_URL_QUERY);
  header('Location: ' . $prefix . '/' . ($query === NULL ? '' : '?' . $query), TRUE, 301);
  exit;
}
// Anything else outside it gets a 404 with a page, as from Apache (a browser
// shows its own error page, of another origin, for an empty one).
if ($prefix !== '' && !str_starts_with($path, $prefix . '/')) {
  header($_SERVER['SERVER_PROTOCOL'] . ' 404 Not Found');
  header('Content-Type: text/html; charset=utf-8');
  echo '<!DOCTYPE html><html><head><title>404 Not Found</title></head><body><h1>Not Found</h1><p>The site is served under ' . htmlspecialchars($prefix) . '/.</p></body></html>';
  exit;
}
$path = substr($path, strlen($prefix));
if ($path === '' || $path === FALSE) {
  $path = '/';
}

// Existing files and directories (and .php scripts) are the server's.
if ($path !== '/' && file_exists($docroot . $path)) {
  return FALSE;
}

// Otherwise find the script, as core's .ht.router.php does: the last .php
// file in the path, else index.php.
$script = 'index.php';
if (str_contains($path, '.php')) {
  $walk = $path;
  do {
    $walk = dirname($walk);
    if (str_ends_with($walk, '.php') && is_file($docroot . $walk)) {
      $script = ltrim($walk, '/');
      break;
    }
  } while ($walk !== '/' && $walk !== '.');
}

$_SERVER['SCRIPT_FILENAME'] = $docroot . '/' . $script;
$_SERVER['SCRIPT_NAME'] = $prefix . '/' . $script;
$_SERVER['PHP_SELF'] = $prefix . '/' . $script;
chdir(dirname($_SERVER['SCRIPT_FILENAME']));
require $_SERVER['SCRIPT_FILENAME'];
