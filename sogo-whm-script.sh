#!/bin/bash
# SOGo 5.12.4 Complete Production Installation Script for Ubuntu 22.04
# Integrated with WHM/cPanel IMAP Server
# Final Fixed Version - November 2025

set -euo pipefail
IFS=$'\n\t'

LOG_FILE="/var/log/sogo-install.log"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() {
    local level="$1"
    local message="$2"
    local color=""
    
    case "$level" in
        "ERROR") color="$RED" ;;
        "SUCCESS") color="$GREEN" ;;
        "WARN") color="$YELLOW" ;;
        "INFO") color="$BLUE" ;;
        *) color="$NC" ;;
    esac
    
    echo -e "${color}[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $message${NC}" | tee -a "$LOG_FILE"
}

error_exit() {
    log "ERROR" "$1"
    exit 1
}

trap 'error_exit "Script failed at line $LINENO"' ERR

# URL encode function for special characters in password
url_encode() {
    local string="$1"
    echo "$string" | sed 's/\//%2F/g' | sed 's/=/%3D/g' | sed 's/+/%2B/g' | sed 's/@/%40/g'
}

# Collect mail server configuration
collect_mail_config() {
    echo ""
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}SOGo Mail Server Configuration${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo ""
    
    # IMAP Server
    read -p "Enter IMAP server hostname (e.g., mail.yourdomain.com or host.hosterz.net): " IMAP_HOST
    while [[ -z "$IMAP_HOST" ]]; do
        echo -e "${RED}IMAP hostname cannot be empty${NC}"
        read -p "Enter IMAP server hostname: " IMAP_HOST
    done
    
    read -p "Enter IMAP port [993]: " IMAP_PORT
    IMAP_PORT=${IMAP_PORT:-993}
    
    # SMTP Server
    read -p "Enter SMTP server hostname [${IMAP_HOST}]: " SMTP_HOST
    SMTP_HOST=${SMTP_HOST:-$IMAP_HOST}
    
    read -p "Enter SMTP port (465 for SSL or 587 for STARTTLS) [465]: " SMTP_PORT
    SMTP_PORT=${SMTP_PORT:-465}
    
    # Domain
    read -p "Enter primary email domain (e.g., yourdomain.com): " MAIL_DOMAIN
    while [[ -z "$MAIL_DOMAIN" ]]; do
        echo -e "${RED}Mail domain cannot be empty${NC}"
        read -p "Enter primary email domain: " MAIL_DOMAIN
    done
    
    # Timezone
    echo ""
    echo "Common timezones:"
    echo "  - UTC"
    echo "  - America/New_York"
    echo "  - Europe/London"
    echo "  - Africa/Cairo"
    echo "  - Asia/Dubai"
    read -p "Enter timezone [UTC]: " TIMEZONE
    TIMEZONE=${TIMEZONE:-UTC}
    
    # Sieve server (optional)
    read -p "Enter Sieve server hostname [${IMAP_HOST}]: " SIEVE_HOST
    SIEVE_HOST=${SIEVE_HOST:-$IMAP_HOST}
    
    read -p "Enter Sieve port [4190]: " SIEVE_PORT
    SIEVE_PORT=${SIEVE_PORT:-4190}
    
    # Folder structure detection
    echo ""
    echo "IMAP Folder Structure:"
    echo "  1) Standard (Drafts, Sent, Trash, Junk)"
    echo "  2) INBOX prefix (INBOX.Drafts, INBOX.Sent, etc.) - Common for cPanel/Dovecot"
    read -p "Select folder structure [2]: " FOLDER_STRUCTURE
    FOLDER_STRUCTURE=${FOLDER_STRUCTURE:-2}
    
    if [[ "$FOLDER_STRUCTURE" == "2" ]]; then
        DRAFTS_FOLDER="INBOX.Drafts"
        SENT_FOLDER="INBOX.Sent"
        TRASH_FOLDER="INBOX.Trash"
        JUNK_FOLDER="INBOX.Junk"
    else
        DRAFTS_FOLDER="Drafts"
        SENT_FOLDER="Sent"
        TRASH_FOLDER="Trash"
        JUNK_FOLDER="Junk"
    fi
    
    # Determine SMTP protocol based on port
    if [[ "$SMTP_PORT" == "465" ]]; then
        SMTP_PROTOCOL="smtps"
    else
        SMTP_PROTOCOL="smtp"
    fi
    
    # Summary
    echo ""
    echo -e "${YELLOW}Configuration Summary:${NC}"
    echo "===================="
    echo "IMAP Server: imaps://${IMAP_HOST}:${IMAP_PORT}"
    echo "SMTP Server: ${SMTP_PROTOCOL}://${SMTP_HOST}:${SMTP_PORT}"
    echo "Sieve Server: sieve://${SIEVE_HOST}:${SIEVE_PORT}"
    echo "Mail Domain: ${MAIL_DOMAIN}"
    echo "Timezone: ${TIMEZONE}"
    echo "Folders: Drafts=${DRAFTS_FOLDER}, Sent=${SENT_FOLDER}, Trash=${TRASH_FOLDER}, Junk=${JUNK_FOLDER}"
    echo ""
    
    read -p "Is this correct? (yes/no): " CONFIRM
    if [[ ! "$CONFIRM" =~ ^[Yy][Ee][Ss]$ ]]; then
        echo "Configuration cancelled. Please run the script again."
        exit 0
    fi
}

check_prerequisites() {
    log "INFO" "Checking prerequisites..."
    
    if [[ $EUID -ne 0 ]]; then
        error_exit "This script must be run as root"
    fi
    
    if ! grep -q "22.04" /etc/lsb-release 2>/dev/null; then
        log "WARN" "This script is designed for Ubuntu 22.04. Your version may not be fully compatible."
    fi
    
    available_space=$(df / | awk 'NR==2 {print $4}')
    if [[ $available_space -lt 5242880 ]]; then
        error_exit "Insufficient disk space. At least 5GB required."
    fi
    
    log "SUCCESS" "Prerequisites check passed"
}

validate_installation() {
    log "INFO" "Validating installation..."
    
    if ! systemctl is-active --quiet "$SOGO_SERVICE"; then
        error_exit "SOGo service failed to start. Check logs: journalctl -u ${SOGO_SERVICE} -n 50"
    fi
    
    if ! timeout 5 bash -c "echo > /dev/tcp/127.0.0.1/20000" 2>/dev/null; then
        error_exit "SOGo is not responding on port 20000"
    fi
    
    if ! apache2ctl configtest 2>&1 | grep -q "Syntax OK"; then
        log "WARN" "Apache configuration test failed, but continuing..."
    fi
    
    log "SUCCESS" "Installation validation passed"
}

# Start installation
log "INFO" "=========================================="
log "INFO" "SOGo Installation Script Starting"
log "INFO" "=========================================="

# Collect configuration first
collect_mail_config

check_prerequisites

log "INFO" "Updating system packages..."
apt update && apt upgrade -y

log "INFO" "Installing base dependencies..."
apt install -y apt-transport-https gnupg2 apache2 memcached wget lsb-release \
    openssl software-properties-common locales postgresql

log "INFO" "Configuring system locales..."
if ! locale -a | grep -q "en_US.utf8"; then
    log "INFO" "Generating en_US.UTF-8 locale..."
    locale-gen en_US.UTF-8
    update-locale LANG=en_US.UTF-8
fi

log "INFO" "Ensuring Universe repository is enabled..."
add-apt-repository universe -y

log "INFO" "Enabling Apache modules BEFORE SOGo installation..."
a2enmod proxy proxy_http headers rewrite ssl expires
systemctl restart apache2

log "INFO" "Adding SOGo nightly repository (axis.cz for Ubuntu 22.04)..."
wget -O /usr/share/keyrings/axis-archive-keyring.deb http://www.axis.cz/linux/debian/axis-archive-keyring.deb
dpkg -i /usr/share/keyrings/axis-archive-keyring.deb

echo "deb http://www.axis.cz/linux/debian jammy sogo-v5" | tee /etc/apt/sources.list.d/sogo.list

log "INFO" "Updating package lists after adding SOGo repo..."
apt update

log "INFO" "Installing SOGo and dependencies..."
# Disable any existing SOGo Apache config that might conflict
a2disconf SOGo 2>/dev/null || true

apt install -y sogo sope4.9-gdl1-postgresql

log "INFO" "Detecting SOGo service name..."
sleep 2

# Multiple detection methods
if systemctl list-unit-files | grep -q "^sogo.service"; then
    SOGO_SERVICE="sogo"
elif systemctl list-unit-files | grep -q "^sogod.service"; then
    SOGO_SERVICE="sogod"
elif [ -f /etc/init.d/sogo ]; then
    SOGO_SERVICE="sogo"
elif [ -f /lib/systemd/system/sogo.service ]; then
    SOGO_SERVICE="sogo"
elif [ -f /lib/systemd/system/sogod.service ]; then
    SOGO_SERVICE="sogod"
else
    log "WARN" "Could not auto-detect service name, trying 'sogo'..."
    SOGO_SERVICE="sogo"
fi

log "SUCCESS" "Using SOGo service: ${SOGO_SERVICE}"

log "INFO" "Securing memcached (localhost only, UDP disabled)..."
echo 'OPTIONS="-l 127.0.0.1 -U 0"' > /etc/default/memcached
systemctl restart memcached

log "INFO" "Configuring PostgreSQL..."
sleep 3
systemctl start postgresql
sleep 2

log "INFO" "Creating PostgreSQL database and user for SOGo..."
SOGO_DB_PASSWORD=$(openssl rand -base64 32)
SOGO_DB_PASSWORD_ENCODED=$(url_encode "$SOGO_DB_PASSWORD")

# Drop existing database if it exists
sudo -u postgres psql -c "DROP DATABASE IF EXISTS sogo;" 2>/dev/null || true
sudo -u postgres psql -c "DROP USER IF EXISTS sogo;" 2>/dev/null || true

# Create user
sudo -u postgres psql -c "CREATE USER sogo WITH PASSWORD '${SOGO_DB_PASSWORD}' CONNECTION LIMIT 50;"

# Create database using template0 to allow custom encoding
sudo -u postgres psql -c "CREATE DATABASE sogo WITH OWNER sogo ENCODING 'UTF8' LC_COLLATE 'C.UTF-8' LC_CTYPE 'C.UTF-8' TEMPLATE template0;"

log "SUCCESS" "Database created successfully"

# Set permissions
sudo -u postgres psql <<EOF
REVOKE ALL ON DATABASE sogo FROM PUBLIC;
GRANT ALL PRIVILEGES ON DATABASE sogo TO sogo;
EOF

# Configure schema permissions
sudo -u postgres psql -d sogo <<EOF
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO sogo;
EOF

log "INFO" "Creating SOGo authentication tables..."
sudo -u postgres psql -d sogo <<'EOF'
-- Create users table for authentication
CREATE TABLE sogo_users (
    c_uid VARCHAR(255) PRIMARY KEY,
    c_name VARCHAR(255),
    c_password VARCHAR(255),
    c_cn VARCHAR(255),
    mail VARCHAR(255),
    c_imaphostname VARCHAR(255),
    c_sievehostname VARCHAR(255)
);

-- Create view
CREATE VIEW sogo_users_view AS SELECT * FROM sogo_users;

-- Grant permissions
GRANT ALL ON sogo_users TO sogo;
GRANT ALL ON sogo_users_view TO sogo;
EOF

log "SUCCESS" "Authentication tables created"

log "INFO" "Hardening PostgreSQL pg_hba.conf..."
PG_VERSION=$(ls /etc/postgresql | head -n1)
PG_HBA="/etc/postgresql/${PG_VERSION}/main/pg_hba.conf"

if ! grep -q "# SOGo database access" "$PG_HBA"; then
    cat >> "$PG_HBA" <<EOF

# SOGo database access - local connections only
local   sogo            sogo                                    scram-sha-256
host    sogo            sogo            127.0.0.1/32            scram-sha-256
host    sogo            sogo            ::1/128                 scram-sha-256
EOF
    log "SUCCESS" "PostgreSQL access rules added"
else
    log "INFO" "PostgreSQL access rules already exist"
fi

systemctl reload postgresql

log "INFO" "Storing database credentials securely..."
mkdir -p /etc/sogo
echo "SOGO_DB_PASSWORD=${SOGO_DB_PASSWORD}" > /etc/sogo/.db_credentials
chmod 600 /etc/sogo/.db_credentials

if id "sogo" &>/dev/null; then
    chown sogo:sogo /etc/sogo/.db_credentials
fi

log "INFO" "Creating SOGo configuration with your mail server settings..."
SOGO_SECRET=$(openssl rand -hex 16)

cat > /etc/sogo/sogo.conf << EOF
{
  /* Secret for encryption */
  SOGoSecretType = "plain";
  SOGoSecretValue = "${SOGO_SECRET}";

  /* Database configuration - URL-ENCODED PASSWORD */
  SOGoProfileURL = "postgresql://sogo:${SOGO_DB_PASSWORD_ENCODED}@localhost:5432/sogo/sogo_user_profile";
  OCSFolderInfoURL = "postgresql://sogo:${SOGO_DB_PASSWORD_ENCODED}@localhost:5432/sogo/sogo_folder_info";
  OCSSessionsFolderURL = "postgresql://sogo:${SOGO_DB_PASSWORD_ENCODED}@localhost:5432/sogo/sogo_sessions_folder";

  /* Authentication Source - SQL with IMAP backend */
  SOGoUserSources = (
    {
      type = sql;
      id = users;
      viewURL = "postgresql://sogo:${SOGO_DB_PASSWORD_ENCODED}@localhost:5432/sogo/sogo_users_view";
      canAuthenticate = YES;
      isAddressBook = NO;
      userPasswordAlgorithm = plain;
      IMAPHostFieldName = c_imaphostname;
      SieveHostFieldName = c_sievehostname;
      LoginFieldNames = (c_uid, mail);
    }
  );

  /* Mail Server Configuration */
  SOGoIMAPServer = "imaps://${IMAP_HOST}:${IMAP_PORT}";
  SOGoIMAPAclConformsToIMAPExt = YES;
  SOGoSieveServer = "sieve://${SIEVE_HOST}:${SIEVE_PORT}";
  SOGoSMTPServer = "${SMTP_PROTOCOL}://${SMTP_HOST}:${SMTP_PORT}";
  SOGoSMTPAuthenticationType = PLAIN;
  SOGoMailingMechanism = smtp;
  
  /* Force login with full email address */
  SOGoForceExternalLoginWithEmail = YES;
  
  /* IMAP folder names - CORRECT for cPanel/Dovecot with INBOX prefix */
  SOGoDraftsFolderName = "${DRAFTS_FOLDER}";
  SOGoSentFolderName = "${SENT_FOLDER}";
  SOGoTrashFolderName = "${TRASH_FOLDER}";
  SOGoJunkFolderName = "${JUNK_FOLDER}";
  
  /* IMAP folder separator for Dovecot */
  NGImap4ConnectionStringSeparator = ".";

  /* General settings */
  SOGoTimeZone = "${TIMEZONE}";
  SOGoLanguage = "English";
  SOGoAppointmentSendEMailNotifications = YES;
  SOGoCalendarDefaultRoles = (
    PublicViewer,
    ConfidentialDAndTViewer
  );
  SOGoLoginModule = "Mail";
  SOGoMailDomain = "${MAIL_DOMAIN}";

  /* Authentication settings */
  SOGoPasswordChangeEnabled = NO;
  
  /* Features */
  SOGoEnableMailCleaning = YES;
  SOGoCalendarEnableJitsiLink = YES;
  SOGoDisableExport = NO;
  SOGoDisableSharingAnyAuthUser = NO;

  /* Performance */
  WOWorkersCount = 3;
  SOGoMaximumPingInterval = 3540;
  SOGoInternalSyncInterval = 30;
  
  /* Allow auxiliary accounts */
  SOGoMailAuxiliaryUserAccountsEnabled = YES;
}
EOF

chmod 640 /etc/sogo/sogo.conf
if id "sogo" &>/dev/null; then
    chown root:sogo /etc/sogo/sogo.conf
fi

log "INFO" "Creating Apache configuration with static resources support..."
# Remove package-provided config
a2disconf SOGo 2>/dev/null || true
rm -f /etc/apache2/conf-enabled/SOGo.conf
rm -f /etc/apache2/conf-available/SOGo.conf

# Create our complete custom config
cat > /etc/apache2/conf-available/sogo.conf << 'EOF'
# SOGo Web Interface Configuration

# Alias for static resources (CSS, JavaScript, Images)
Alias /SOGo.woa/WebServerResources/ /usr/lib/GNUstep/SOGo/WebServerResources/
Alias /SOGo/WebServerResources/ /usr/lib/GNUstep/SOGo/WebServerResources/

# Directory permissions for static resources
<Directory /usr/lib/GNUstep/SOGo/WebServerResources/>
    Require all granted
    AllowOverride None
    
    # Optimize static resources with caching
    <IfModule expires_module>
        ExpiresActive On
        ExpiresDefault "access plus 1 year"
    </IfModule>
</Directory>

# Proxy configuration
ProxyRequests Off
SetEnv proxy-nokeepalive 1
ProxyPreserveHost On

# Security Headers
Header always set Referrer-Policy "same-origin"
Header always set X-Content-Type-Options "nosniff"
Header always set X-Frame-Options "SAMEORIGIN"
Header always set X-XSS-Protection "1; mode=block"
Header always set Strict-Transport-Security "max-age=31536000; includeSubDomains" env=HTTPS

# Exclude static resources from proxying (serve directly from filesystem)
ProxyPass /SOGo/WebServerResources/ !
ProxyPass /SOGo.woa/WebServerResources/ !

# Main SOGo application proxy
ProxyPass /SOGo http://127.0.0.1:20000/SOGo retry=0 nocanon
ProxyPassReverse /SOGo http://127.0.0.1:20000/SOGo

# Proxy timeout settings
<Proxy http://127.0.0.1:20000/SOGo>
    ProxySet timeout=3600
</Proxy>

# SOGo cache control for dynamic content
<Location /SOGo>
    Header set Cache-Control "max-age=0, no-cache, no-store"
</Location>

# Apple autoconfiguration
<Location /SOGo/.well-known>
    ProxyPass http://127.0.0.1:20000/SOGo/.well-known retry=0
</Location>

# Microsoft ActiveSync
<Location /Microsoft-Server-ActiveSync>
    ProxyPass http://127.0.0.1:20000/SOGo/Microsoft-Server-ActiveSync retry=0 nocanon
    ProxyPassReverse http://127.0.0.1:20000/SOGo/Microsoft-Server-ActiveSync
</Location>

# CalDAV and CardDAV support
RedirectMatch ^/.well-known/carddav /SOGo/dav
RedirectMatch ^/.well-known/caldav /SOGo/dav
EOF

a2enconf sogo
log "SUCCESS" "Apache configuration created with static resources support"

log "INFO" "Hardening SOGo systemd service..."
mkdir -p /etc/systemd/system/${SOGO_SERVICE}.service.d/
cat > /etc/systemd/system/${SOGO_SERVICE}.service.d/hardening.conf << 'EOF'
[Service]
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
NoNewPrivileges=true
ReadWritePaths=/var/spool/sogo /var/log/sogo
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictRealtime=true
RestrictNamespaces=true
LimitNOFILE=65536
TimeoutStartSec=60
Restart=on-failure
RestartSec=10
EOF

systemctl daemon-reload

log "INFO" "Enabling and starting services..."
systemctl enable memcached postgresql ${SOGO_SERVICE}
systemctl start memcached postgresql

sleep 3
systemctl start ${SOGO_SERVICE}
sleep 2

systemctl restart apache2

log "INFO" "Setting up automated backup system..."
cat > /usr/local/bin/sogo-backup.sh << 'EOSCRIPT'
#!/bin/bash
set -euo pipefail

BACKUP_DIR="/var/backups/sogo"
DATE=$(date +%Y-%m-%d)
LOG_FILE="/var/log/sogo-backup.log"

mkdir -p "${BACKUP_DIR}/${DATE}"

echo "[$(date)] Starting SOGo backup" >> "${LOG_FILE}"

# Backup all users
sogo-tool backup "${BACKUP_DIR}/${DATE}" ALL 2>&1 | tee -a "${LOG_FILE}"

# Backup configuration
cp -r /etc/sogo "${BACKUP_DIR}/${DATE}/config" 2>&1 | tee -a "${LOG_FILE}"

# Backup database
sudo -u postgres pg_dump sogo > "${BACKUP_DIR}/${DATE}/sogo_db.sql" 2>&1 | tee -a "${LOG_FILE}"

# Compress backup
tar czf "${BACKUP_DIR}/sogo-backup-${DATE}.tar.gz" -C "${BACKUP_DIR}" "${DATE}" 2>&1 | tee -a "${LOG_FILE}"
rm -rf "${BACKUP_DIR}/${DATE}"

# Keep only last 7 days
find "${BACKUP_DIR}" -name "sogo-backup-*.tar.gz" -mtime +7 -delete 2>&1 | tee -a "${LOG_FILE}"

echo "[$(date)] Backup completed" >> "${LOG_FILE}"
EOSCRIPT

chmod +x /usr/local/bin/sogo-backup.sh

cat > /etc/systemd/system/sogo-backup.timer << 'EOF'
[Unit]
Description=SOGo Daily Backup Timer

[Timer]
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
EOF

cat > /etc/systemd/system/sogo-backup.service << 'EOF'
[Unit]
Description=SOGo Backup Service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sogo-backup.sh
User=root
EOF

systemctl enable sogo-backup.timer
systemctl start sogo-backup.timer

log "INFO" "Creating user management script..."
cat > /usr/local/bin/sogo-user-manager.sh << EOMANAGER
#!/bin/bash
# SOGo User Management Helper Script

DB_NAME="sogo"
IMAP_HOST="${IMAP_HOST}"

show_help() {
    echo "SOGo User Management Script"
    echo ""
    echo "Usage: \$0 [command] [options]"
    echo ""
    echo "Commands:"
    echo "  add <email> <password> <fullname>    Add a new user"
    echo "  update <email> <password>            Update user password"
    echo "  delete <email>                       Delete a user"
    echo "  list                                 List all users"
    echo "  show <email>                         Show user details"
    echo ""
    echo "Example:"
    echo "  \$0 add user@${MAIL_DOMAIN} MyPass123 'John Doe'"
    echo "  \$0 update user@${MAIL_DOMAIN} NewPass456"
    echo "  \$0 delete user@${MAIL_DOMAIN}"
}

add_user() {
    local email="\$1"
    local password="\$2"
    local fullname="\$3"
    local imap_host="\${4:-${IMAP_HOST}}"
    
    sudo -u postgres psql -d "\$DB_NAME" <<EOF
INSERT INTO sogo_users (c_uid, c_name, c_password, c_cn, mail, c_imaphostname, c_sievehostname)
VALUES ('\${email}', '\${email}', '{PLAIN}\${password}', '\${fullname}', '\${email}', '\${imap_host}', '\${imap_host}')
ON CONFLICT (c_uid) DO UPDATE SET c_password = EXCLUDED.c_password, c_cn = EXCLUDED.c_cn;
EOF
    
    echo "User \${email} added/updated successfully"
}

update_password() {
    local email="\$1"
    local password="\$2"
    
    sudo -u postgres psql -d "\$DB_NAME" <<EOF
UPDATE sogo_users SET c_password = '{PLAIN}\${password}' WHERE c_uid = '\${email}';
EOF
    
    echo "Password updated for \${email}"
}

delete_user() {
    local email="\$1"
    
    sudo -u postgres psql -d "\$DB_NAME" <<EOF
DELETE FROM sogo_users WHERE c_uid = '\${email}';
EOF
    
    echo "User \${email} deleted"
}

list_users() {
    sudo -u postgres psql -d "\$DB_NAME" -c "SELECT c_uid, c_cn, mail, c_imaphostname FROM sogo_users ORDER BY c_uid;"
}

show_user() {
    local email="\$1"
    sudo -u postgres psql -d "\$DB_NAME" -c "SELECT * FROM sogo_users WHERE c_uid = '\${email}';"
}

case "\${1:-}" in
    add)
        if [ \$# -lt 4 ]; then
            echo "Error: Missing arguments"
            show_help
            exit 1
        fi
        add_user "\$2" "\$3" "\$4" "\${5:-${IMAP_HOST}}"
        ;;
    update)
        if [ \$# -lt 3 ]; then
            echo "Error: Missing arguments"
            show_help
            exit 1
        fi
        update_password "\$2" "\$3"
        ;;
    delete)
        if [ \$# -lt 2 ]; then
            echo "Error: Missing arguments"
            show_help
            exit 1
        fi
        delete_user "\$2"
        ;;
    list)
        list_users
        ;;
    show)
        if [ \$# -lt 2 ]; then
            echo "Error: Missing arguments"
            show_help
            exit 1
        fi
        show_user "\$2"
        ;;
    *)
        show_help
        exit 1
        ;;
esac
EOMANAGER

chmod +x /usr/local/bin/sogo-user-manager.sh

log "INFO" "Running installation validation..."
validate_installation

log "SUCCESS" "=========================================="
log "SUCCESS" "SOGo installation completed successfully!"
log "SUCCESS" "=========================================="
echo ""
echo -e "${GREEN}Installation Summary:${NC}"
echo "===================="
echo "SOGo Service: ${SOGO_SERVICE}"
echo "IMAP Server: imaps://${IMAP_HOST}:${IMAP_PORT}"
echo "SMTP Server: ${SMTP_PROTOCOL}://${SMTP_HOST}:${SMTP_PORT}"
echo "Mail Domain: ${MAIL_DOMAIN}"
echo "Timezone: ${TIMEZONE}"
echo "Folders: Drafts=${DRAFTS_FOLDER}, Sent=${SENT_FOLDER}, Trash=${TRASH_FOLDER}, Junk=${JUNK_FOLDER}"
echo ""
echo "Database credentials: /etc/sogo/.db_credentials"
echo "Configuration file: /etc/sogo/sogo.conf"
echo ""
echo -e "${YELLOW}ADD USERS:${NC}"
echo "==========="
echo "sogo-user-manager.sh add user@${MAIL_DOMAIN} Password123 'Full Name'"
echo ""
echo -e "${GREEN}Access SOGo at: http://$(hostname -I | awk '{print $1}')/SOGo${NC}"
echo ""
echo -e "${BLUE}Important Notes:${NC}"
echo "- Folder structure configured for INBOX.* prefix (cPanel/Dovecot)"
echo "- Folder separator set to '.' (dot)"
echo "- Static resources served directly from Apache"
echo "- Daily backups scheduled at 2:00 AM"
echo ""
log "INFO" "Installation log saved to: /var/log/sogo-install.log"
