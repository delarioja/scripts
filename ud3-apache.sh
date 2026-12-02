#!/usr/bin/env bash
# =============================================================================
#  ud3-apache.sh  ·  ASO · UD3 Servidor web · Tarea obligatoria
#  Fernando Barcina Pérez · https://github.com/delarioja/scripts
#  Probado en Ubuntu Server 26.04 LTS (Apache 2.4.66)
#
#  Monta en Apache dos hosts virtuales de la red de laboratorio delarioja.red:
#
#   1) http://intranet.delarioja.red:8080   (host virtual por nombre y puerto)
#        DirectoryIndex, ErrorDocument, Alias /wiki, Redirect /web-real,
#        carpeta /privada con Options +Indexes, AllowOverride y Require not ip
#
#   2) https://www.delarioja.red             (HTTPS con certificado autofirmado)
#        redirección 301 desde http, página 404 propia, /blog mediante enlace
#        simbólico (FollowSymLinks) y /administrator con usuario y contraseña
#
#  Uso (en Servidor1):   sudo ./ud3-apache.sh "Nombre Apellido"
#                        sudo ./ud3-apache.sh deshacer      (lo quita todo)
#  Uso (en Cliente1):         ./ud3-apache.sh comprobar     (no necesita root)
#
#  No lo ejecutes "a ciegas": léelo antes. En la tarea tendrás que explicar
#  qué hace cada bloque y cada directiva.
# =============================================================================
# Opciones de seguridad de bash para este script:
#   set -e  -> si un comando falla, el script se detiene en ese punto
#              (así no seguimos configurando Apache sobre un paso que ha fallado)
#   set -u  -> usar una variable que no existe es un error (evita erratas
#              como $DOMNIO en lugar de $DOMINIO, que valdría "" sin avisar)
set -e
set -u

DOMINIO="delarioja.red"
INTRANET="intranet.$DOMINIO"
WWW="www.$DOMINIO"
WEBROOT="/var/www"
EXTRA="/srv/delarioja"                    # contenido fuera del DocumentRoot
CERT="/etc/ssl/certs/$DOMINIO.crt"
CLAVE="/etc/ssl/private/$DOMINIO.key"
HTPASSWD="/etc/apache2/.htpasswd"

# -----------------------------------------------------------------------------
#  Parámetro de la línea de comandos
#   $# = número de parámetros que ha recibido el script
#   $1 = el primer parámetro (lo que va detrás de ./ud3-apache.sh)
#  Lo guardamos en PARAMETRO; si no hay ninguno, PARAMETRO queda vacío ("").
#  (Con "set -u", usar $1 cuando no existe sería un error: por eso miramos $#.)
# -----------------------------------------------------------------------------
if test $# -ge 1; then          # -ge = mayor o igual (greater or equal)
  PARAMETRO="$1"
else
  PARAMETRO=""
fi
# Nota: "test condición" y "[ condición ]" son lo mismo; los corchetes son
# otra forma de escribir la orden test (por eso llevan espacios alrededor).

# -----------------------------------------------------------------------------
#  comprobar: pruebas con curl desde cualquier equipo (ideal: Cliente1)
# -----------------------------------------------------------------------------
if test "$PARAMETRO" = "comprobar"; then
  # "command -v curl" escribe la ruta de curl (p. ej. /usr/bin/curl) si está
  # instalado y termina con error si no existe; es parecido a "which curl",
  # pero viene integrado en bash. Su salida no nos interesa: va a /dev/null.
  # El ! niega la condición: "si curl NO está instalado..."
  if ! command -v curl > /dev/null; then
    echo "Instala curl: sudo apt install curl"
    exit 1
  fi
  ok=0; total=0
  prueba() {   # $1 = código esperado, $2 = descripción, resto = opciones de curl
    local esperado="$1" desc="$2"; shift 2
    local codigo; codigo=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 "$@" || true)
    total=$((total+1))
    if [ "$codigo" = "$esperado" ]; then ok=$((ok+1)); printf "  \e[32m✔\e[0m %-3s %s\n" "$codigo" "$desc"
    else printf "  \e[31m✘\e[0m %-3s %s (se esperaba %s)\n" "${codigo:-000}" "$desc" "$esperado"; fi
  }
  autor=$(curl -s --max-time 5 "http://$INTRANET:8080/" | grep -o 'Responsable: <b>[^<]*' | sed 's/.*<b>//' || true)
  echo "Comprobando el servidor web de: ${autor:-(no se ha podido leer la intranet)}"
  echo "Equipo: $(hostname) · $(date '+%d/%m/%Y %H:%M')"
  echo "intranet.delarioja.red:8080"
  prueba 200 "DirectoryIndex sirve inicio.html"      "http://$INTRANET:8080/"
  prueba 200 "Alias /wiki/ (fuera del DocumentRoot)" "http://$INTRANET:8080/wiki/"
  prueba 200 "/privada/ con Options +Indexes"        "http://$INTRANET:8080/privada/"
  prueba 404 "ErrorDocument 404 con mensaje propio"  "http://$INTRANET:8080/no-esta.html"
  prueba 301 "Redirect permanent /web-real"          "http://$INTRANET:8080/web-real"
  echo "www.delarioja.red"
  prueba 301 "http:// redirige a https://"           "http://$WWW/"
  prueba 200 "https://www (certificado autofirmado)" "https://$WWW/"
  prueba 200 "/blog/ a través de un enlace simbólico" "https://$WWW/blog/"
  prueba 404 "ErrorDocument 404 con página propia"   "https://$WWW/no-esta.html"
  prueba 401 "/administrator/ sin credenciales"      "https://$WWW/administrator/"
  prueba 200 "/administrator/ como neo"              -u 'neo:Matrix.2026' "https://$WWW/administrator/"
  prueba 401 "/administrator/ como trinity (no está en Require user)" -u 'trinity:Matrix.2026' "https://$WWW/administrator/"
  echo "Resultado: $ok de $total pruebas correctas"
  exit 0
fi

# --- A partir de aquí hace falta ser root ------------------------------------
# "id -u" escribe el número de usuario (UID) de quien ejecuta el script; root es
# el 0. $( ) ejecuta un comando y guarda lo que escribe en la variable.
USUARIO=$(id -u)
if test "$USUARIO" -ne 0; then  # -ne = distinto (not equal), para números
  echo "Ejecútalo con sudo"
  exit 1
fi

recargar() {                 # comprueba la sintaxis y reinicia Apache
  apache2ctl configtest
  if [ -d /run/systemd/system ]; then systemctl restart apache2
  else apache2ctl -k restart 2>/dev/null || apache2ctl -k start; fi
}

# deshacer: borra todo lo que crea el script y deja Apache como estaba
if test "$PARAMETRO" = "deshacer"; then
  a2dissite -q "$INTRANET" "$WWW" 2>/dev/null || true
  rm -f /etc/apache2/sites-available/{"$INTRANET","$WWW"}.conf
  rm -rf "$WEBROOT/$INTRANET" "$WEBROOT/$WWW" "$EXTRA" "$HTPASSWD" "$CERT" "$CLAVE"
  rm -rf /var/log/apache2/"$INTRANET" /var/log/apache2/"$WWW"
  a2dismod -q ssl 2>/dev/null || true
  a2ensite -q 000-default
  recargar
  echo "Configuración de la UD3 eliminada. Apache vuelve a su estado inicial."
  exit 0
fi

# Si no es "comprobar" ni "deshacer", el parámetro es el nombre del alumno.
# Si no se ha escrito ninguno, se pregunta por teclado:
#   test -z  -> verdadero si la cadena está vacía (zero length)
#   read -p  -> muestra un mensaje y guarda lo que escribas en la variable ALUMNO
#   read -r  -> no interpreta las barras invertidas \ (se guardan tal cual)
ALUMNO="$PARAMETRO"
if test -z "$ALUMNO"; then
  read -r -p "Escribe tu nombre y apellido: " ALUMNO
fi

# --- 1. Paquetes ----------------------------------------------------------------
#  apache2 (servidor web), apache2-utils (htpasswd, ab), openssl (certificados)
echo "[1/8] Instalando paquetes..."
apt-get update -qq
apt-get install -y -qq apache2 apache2-utils openssl curl tree >/dev/null

# --- 2. Estructura de carpetas ------------------------------------------------
echo "[2/8] Creando carpetas y páginas..."
mkdir -p "$WEBROOT/$INTRANET/privada" "$WEBROOT/$WWW/administrator" \
         "$EXTRA/wiki" "$EXTRA/blog" /var/log/apache2/{"$INTRANET","$WWW"}
# Ficheros "peligrosos" de prueba (vacíos) para practicar con .htaccess
touch "$WEBROOT/$INTRANET/privada/"{troyano.exe,prog.bat,espia.sh,informe.pdf,notas.txt}
# /blog del sitio www es un enlace simbólico a una carpeta de fuera
#   -s  enlace simbólico (no un enlace duro)
#   -f  si ya existe un /blog, lo sustituye (el script se puede repetir)
#   -n  si /blog ya es un enlace a una carpeta, lo reemplaza; sin -n, ln
#       entraría en esa carpeta y crearía el enlace DENTRO de ella
ln -sfn "$EXTRA/blog" "$WEBROOT/$WWW/blog"

# Función "pagina": crea páginas HTML que tienen todas la misma estructura
# (cabecera, estilos y cuerpo) y solo cambian el título y el contenido.
# Así no repetimos el mismo HTML seis veces.
#   Uso: pagina <fichero> <título> <contenido html>
#   Dentro de la función, $1, $2 y $3 son SUS parámetros (no los del script).
#   cat > "$1" <<EOF ... EOF escribe en el fichero $1 todo el texto que hay
#   hasta la línea EOF, sustituyendo antes las variables ($2, $3...).
pagina() {
  cat > "$1" <<EOF
<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><title>$2</title>
<style>body{font-family:Ubuntu,Arial,sans-serif;max-width:46rem;margin:2rem auto;padding:0 1rem;line-height:1.5}
h1{color:#7a2e1f}code{background:#eee;padding:0 .3em}</style></head>
<body>$3</body></html>
EOF
}
pagina "$WEBROOT/$INTRANET/inicio.html" "Intranet $DOMINIO" \
 "<h1>Intranet de $DOMINIO</h1><p>Responsable: <b>$ALUMNO</b></p>
  <p>Esta página es <code>inicio.html</code>: la sirve <code>DirectoryIndex</code> aunque no se llame index.html.</p>
  <ul><li><a href='/wiki/'>Wiki</a> (Alias)</li><li><a href='/privada/'>Privada</a> (Indexes)</li>
  <li><a href='/web-real'>Web real</a> (Redirect)</li></ul>"
pagina "$EXTRA/wiki/index.html" "Wiki" \
 "<h1>Wiki de la intranet</h1><p>Estás en <code>$EXTRA/wiki</code>, fuera del DocumentRoot: la publica la directiva <code>Alias</code>. ($ALUMNO)</p>"
pagina "$WEBROOT/$WWW/index.html" "$WWW" \
 "<h1>Sitio público $WWW</h1><p>Servidor web de <b>$ALUMNO</b> · conexión cifrada con HTTPS</p>
  <ul><li><a href='/blog/'>Blog</a> (enlace simbólico)</li><li><a href='/administrator/'>Administración</a> (usuario y contraseña)</li></ul>"
pagina "$WEBROOT/$WWW/no-encontrada.html" "Página no encontrada" \
 "<h1>Error 404</h1><p>La página que buscas no existe en el servidor de $ALUMNO. La muestra <code>ErrorDocument 404</code>.</p>"
pagina "$EXTRA/blog/index.html" "Blog" \
 "<h1>Blog</h1><p>Llegas aquí por el enlace simbólico <code>$WEBROOT/$WWW/blog → $EXTRA/blog</code> (<code>FollowSymLinks</code>). ($ALUMNO)</p>"
pagina "$WEBROOT/$WWW/administrator/index.html" "Administración" \
 "<h1>Zona de administración</h1><p>Si ves esto, Apache te ha autenticado y autorizado. ($ALUMNO)</p>"
# Root es el dueño; Apache (usuario www-data) solo necesita leer
#   -R      recursivo: la carpeta y todo lo que tiene dentro
#   u=rwX   el dueño (user) puede leer, escribir y "X"
#   go=rX   el grupo (group) y los demás (others) pueden leer y "X"
#   X mayúscula = permiso de ejecución SOLO para las carpetas (y para los
#   ficheros que ya eran ejecutables). En una carpeta, "x" significa poder
#   entrar en ella, y Apache lo necesita; las páginas .html no necesitan
#   ejecución, y con x minúscula se la daríamos a todos los ficheros.
chmod -R u=rwX,go=rX "$WEBROOT/$INTRANET" "$WEBROOT/$WWW" "$EXTRA"

# --- 3. Certificado autofirmado -------------------------------------------------
#  -x509 -> certificado autofirmado directamente · -noenc -> clave sin contraseña
#  subjectAltName -> nombres válidos (los navegadores ya no miran el CN)
#  basicConstraints CA:FALSE -> es un certificado de servidor, no de una CA
echo "[3/8] Generando el certificado autofirmado..."
ALUMNO_ASCII=$(echo "$ALUMNO" | iconv -f UTF-8 -t ASCII//TRANSLIT 2>/dev/null || echo "alumno")
openssl req -x509 -noenc -days 365 -newkey rsa:2048 \
  -keyout "$CLAVE" -out "$CERT" \
  -subj "/C=ES/ST=La Rioja/O=ASO UD3/OU=$ALUMNO_ASCII/CN=*.$DOMINIO" \
  -addext "subjectAltName=DNS:*.$DOMINIO,DNS:$DOMINIO" \
  -addext "basicConstraints=critical,CA:FALSE" 2>/dev/null
chmod 600 "$CLAVE"                          # la clave privada, solo para root

# --- 4. Usuarios para /administrator --------------------------------------------
#  -c crea el fichero · -b contraseña en la línea · -B cifra con bcrypt
echo "[4/8] Creando los usuarios neo, trinity y delarioja..."
htpasswd -cbB "$HTPASSWD" neo       'Matrix.2026'    2>/dev/null
htpasswd  -bB "$HTPASSWD" trinity   'Matrix.2026'    2>/dev/null
htpasswd  -bB "$HTPASSWD" delarioja 'Delarioja.2026' 2>/dev/null
chown root:www-data "$HTPASSWD"; chmod 640 "$HTPASSWD"

# --- 5. Host virtual intranet.delarioja.red (puerto 8080, sin cifrar) ---------
echo "[5/8] Escribiendo el host virtual $INTRANET..."
cat > "/etc/apache2/sites-available/$INTRANET.conf" <<EOF
# Apache tiene que escuchar también en el puerto 8080
Listen 8080

<VirtualHost *:8080>
    ServerName   $INTRANET
    DocumentRoot $WEBROOT/$INTRANET

    # Fichero que se sirve si la URL acaba en una carpeta (por orden)
    DirectoryIndex inicio.html index.html

    # Mensaje propio para el error 404 (aquí, un texto)
    ErrorDocument 404 "Error 404 · Esta página no existe en la intranet"

    # Alias: publica una carpeta que está fuera del DocumentRoot
    Alias /wiki/ "$EXTRA/wiki/"
    <Directory "$EXTRA/wiki">
        Options -Indexes
        Require all granted
    </Directory>

    # Redirección permanente (301) a una web real
    Redirect permanent /web-real https://delarioja.org/

    # Carpeta privada: lista su contenido, admite .htaccess
    # y deja entrar a todos MENOS a la IP 192.168.1.1
    <Directory "$WEBROOT/$INTRANET/privada">
        Options +Indexes
        AllowOverride All
        <RequireAll>
            Require all granted
            Require not ip 192.168.1.1
        </RequireAll>
    </Directory>

    ErrorLog  /var/log/apache2/$INTRANET/error.log
    CustomLog /var/log/apache2/$INTRANET/access.log combined
</VirtualHost>
EOF

# --- 6. Host virtual www.delarioja.red (HTTPS) --------------------------------
echo "[6/8] Escribiendo el host virtual $WWW..."
cat > "/etc/apache2/sites-available/$WWW.conf" <<EOF
# Puerto 80: solo redirige a HTTPS (301 = movido permanentemente)
<VirtualHost *:80>
    ServerName  $WWW
    ServerAlias $DOMINIO
    Redirect permanent / https://$WWW/
</VirtualHost>

# Puerto 443: el sitio de verdad, cifrado con TLS
<VirtualHost *:443>
    ServerName   $WWW
    ServerAlias  $DOMINIO
    DocumentRoot $WEBROOT/$WWW

    SSLEngine on
    SSLCertificateFile    $CERT
    SSLCertificateKeyFile $CLAVE

    # Sin listados y siguiendo enlaces simbólicos (los necesita /blog)
    <Directory "$WEBROOT/$WWW">
        Options -Indexes +FollowSymLinks
        AllowOverride None
        Require all granted
    </Directory>
    # Destino del enlace simbólico /blog
    <Directory "$EXTRA/blog">
        Require all granted
    </Directory>

    ErrorDocument 404 /no-encontrada.html

    # Zona con usuario y contraseña (Basic: solo tiene sentido con HTTPS)
    <Directory "$WEBROOT/$WWW/administrator">
        AuthType Basic
        AuthName "Administración de $WWW"
        AuthUserFile $HTPASSWD
        Require user neo delarioja
    </Directory>

    ErrorLog  /var/log/apache2/$WWW/error.log
    CustomLog /var/log/apache2/$WWW/access.log combined
</VirtualHost>
EOF

# --- 7. Activar módulos y sitios ---------------------------------------------
echo "[7/8] Activando el módulo ssl y los sitios..."
a2enmod -q ssl
a2ensite -q "$INTRANET" "$WWW"
# El propio servidor también tiene que resolver los nombres
grep -q "$WWW" /etc/hosts || echo "127.0.1.1 $WWW $INTRANET $DOMINIO" >> /etc/hosts
recargar

# --- 8. Resumen ----------------------------------------------------------------
echo "[8/8] Hecho."
cat <<EOF

=====================================================================
 Sitios de $ALUMNO
   http://$INTRANET:8080/   (/wiki/  /privada/  /web-real)
   https://$WWW/            (/blog/  /administrator/)
 Usuarios de /administrator:  neo / Matrix.2026   trinity / Matrix.2026
                              delarioja / Delarioja.2026
 Siguientes pasos:
   sudo apache2ctl -S                     (hosts virtuales activos)
   ./ud3-apache.sh comprobar              (desde Cliente1)
 Cliente1 debe resolver $WWW e $INTRANET a la IP de este servidor
 (DNS de la UD2 o /etc/hosts).
=====================================================================
EOF
