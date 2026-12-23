#!/usr/bin/env bash
set -euo pipefail
# sshd работает через стандартные потоки. Все команды сервера обрабатывает тестовый ForceCommand.
DND="$(cd "$(dirname "$0")/.." && pwd)/dnd"
if (( $# != 0 && $# != 2 )); then
    echo "Usage: bash tests/ssh-agent.sh [TEST_AGENT_SOCKET TEST_PUBLIC_KEY]" >&2
    exit 1
fi
box=$(mktemp -d /tmp/dnd-check.XXXXXXXX)
export HOME="$box" TMPDIR="$box" USER="$(id -un)" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export PATH="$box/bin:/usr/bin:/bin:/usr/sbin"
unset SSH_AUTH_SOCK SSH_AGENT_PID SSH_ASKPASS SSH_PORT SSH_USER SSH_HOST SUDO_PASSWORD
unset WORKTREE_DIR WORKTREE_BRANCH SERVICE_NAME SOURCE_BRANCH BACKUP_PATH PROJECT_PATH
mkdir "$box"/{bin,server,project} "$box/server/deploy"
cleanup() {
    if [[ -n "$agent" ]]; then
        kill "$agent" 2>/dev/null || true
        wait "$agent" || true
    fi
    rm -rf -- "$box"
}
agent=
trap cleanup EXIT
trap 'code=$?; echo "test failed at line $LINENO code $code" >&2; tail -n 80 "$box"/.dnd/logs/* "$box"/{commands,output,server.log} 2>/dev/null || true' ERR
if (( $# == 2 )); then
    [[ -S "$1" && "$2" == *.pub ]]
    ln -s "$(realpath "$1")" "$box/agent"
    cp "$2" "$box/client.pub"
else
    ssh-keygen -q -t ed25519 -N '' -f "$box/client"
    ssh-agent -D -a "$box/agent" >/dev/null 2>&1 &
    agent=$!
    for i in {1..60}; do
        [[ -S $box/agent ]] && break
        sleep .05
    done
    SSH_AUTH_SOCK="$box/agent" ssh-add -q "$box/client"
    rm "$box/client"
fi

cd "$box"
mkdir .ssh
cp client.pub ".ssh/public key.pub"
ssh-keygen -q -t ed25519 -N '' -f host
echo "[dummy.invalid]:2222 $(cat host.pub)" >known_hosts
sshd=$(command -v sshd)
cat >server.conf <<EOF
HostKey $box/host
PidFile $box/sshd.pid
AuthorizedKeysFile $box/client.pub
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
StrictModes no
UsePAM no
AllowUsers $USER
PermitUserEnvironment no
PermitUserRC no
DisableForwarding yes
PermitTTY no
ForceCommand $box/remote
LogLevel VERBOSE
EOF
cat >client.conf <<EOF
Host demo
    HostName dummy.invalid
    Port 2222
    IdentityAgent $box/agent
    IdentityFile "$box/.ssh/public key.pub"
    IdentitiesOnly yes
    UserKnownHostsFile $box/known_hosts
    GlobalKnownHostsFile none
    ProxyCommand $sshd -i -e -f $box/server.conf 2>> $box/server.log
EOF
cat >bin/ssh <<'EOF'
#!/usr/bin/env bash
[[ -z ${SUDO_PASSWORD+x} ]] || exit 90
if [[ $1 == '-F' ]]; then
    if [[ -f "$HOME/disconnect" ]]; then
        rm "$HOME/disconnect"
        /usr/bin/ssh -F none -O exit -S "$(tail -n1 "$HOME/sockets")" demo || exit 90
    fi
    exec /usr/bin/ssh "$@"
fi
[[ $2 != -S ]] || echo "$3" >> "$HOME/sockets"
exec /usr/bin/ssh -F "$HOME/client.conf" "$@"
EOF
cat >bin/dotnet <<'EOF'
#!/usr/bin/env bash
[[ -z ${SUDO_PASSWORD+x} ]] || exit 90
if [[ $1 == publish ]]; then
    while [[ $1 != -o ]]; do shift; done
    mkdir "$2"
    echo new > "$2/version"
fi
EOF
cat >remote <<'EOF'
#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/server"
cmd=$SSH_ORIGINAL_COMMAND
echo "$cmd" >> ../commands
dir=
if [[ -f current ]]; then
    read -r dir <current
    [[ $dir =~ ^dnd-deploy\.[a-zA-Z0-9]{10}$ && -d $dir && ! -L $dir ]]
fi
if [[ $cmd == "sudo -S "* ]]; then
    read -r password
    [[ $password == synthetic-sudo ]]
    cmd=${cmd#sudo -S }
fi
case "$cmd" in
    "echo OK") echo OK ;;
    "command -v tar"*) command -v tar && command -v gzip ;;
    "mktemp -d /tmp/dnd-deploy.XXXXXXXXXX")
        [[ ! -e current && $cmd == "$SSH_ORIGINAL_COMMAND" ]]
        dir=$(mktemp -d dnd-deploy.XXXXXXXXXX)
        echo "$dir" >current
        echo "Login banner"
        echo "/tmp/$dir"
        ;;
    "cat > '/tmp/$dir/app.tar.gz'")
        [[ -n $dir && $cmd == "$SSH_ORIGINAL_COMMAND" ]]
        if [[ -f interrupt-upload ]]; then
            rm interrupt-upload
            kill -TERM -- "-$(cat ../dnd.pid)"
            exit 1
        fi
        cat >"$dir/app.tar.gz"
        [[ ! -f fail-upload ]]
        ;;
    "rm -rf -- '/tmp/$dir'")
        [[ -n $dir && $cmd == "$SSH_ORIGINAL_COMMAND" ]]
        rm -f -- "$dir/app.tar.gz" "$dir/backup.tar.gz"
        rmdir -- "$dir"
        rm current
        ;;
    "tar -tzf "*"backup.tar.gz'"*) tar -tzf backup.tar.gz >/dev/null ;;
    "[ -d '/opt/test' ]") [[ -d deploy ]] ;;
    "mkdir -p ~/"*|"ls -1r "*"tail -n +4"*|"echo '/opt/test'"* ) : ;;
    "tar -czf - -C '/opt/test' . > '/tmp/$dir/backup.tar.gz'")
        [[ -n $dir && $SSH_ORIGINAL_COMMAND == "sudo -S "* ]]
        tar -czf "$dir/backup.tar.gz" -C deploy .
        ;;
    "mv '/tmp/$dir/backup.tar.gz' ~/"*)
        [[ -n $dir && -s $dir/backup.tar.gz ]]
        mv "$dir/backup.tar.gz" backup.tar.gz
        ;;
    "systemctl stop 'test'"*) echo inactive >service ;;
    "mkdir -p '/opt/test'") mkdir -p deploy ;;
    "find '/opt/test'"*|"rm -rf '/opt/test'")
        rm -f deploy/version
        if [[ -f interrupt ]]; then
            signal=$(cat interrupt)
            rm interrupt
            if [[ -f corrupt ]]; then
                echo damaged >backup.tar.gz
                echo partial >deploy/version
            fi
            kill -s "$signal" -- "-$(cat ../dnd.pid)"
            sleep 0.3
        elif [[ "$cmd" == "rm -rf "* && -f interrupt-rollback ]]; then
            signal=$(cat interrupt-rollback)
            rm interrupt-rollback
            kill -s "$signal" -- "-$(cat ../dnd.pid)"
            sleep 0.3
        fi
        ;;
    "tar -xzf '/tmp/$dir/app.tar.gz' -C '/opt/test'")
        [[ -n $dir ]]
        tar -xzf "$dir/app.tar.gz" -C deploy
        ;;
    "tar -xzf "*"backup.tar.gz'"*) tar -xzf backup.tar.gz -C deploy ;;
    "systemctl start 'test'") echo active >service ;;
    "systemctl is-active 'test'")
        if [[ -f failed ]]; then
            echo failed
        elif [[ -f lose-connection ]]; then
            touch ../disconnect
            echo failed
        else
            cat service
        fi
        ;;
    "ls -1t "*"backups/"*|"ls -1r "*"backups/"*) echo backup ;;
    "ls -1 ~/.dnd/backups/"*) echo test ;;
    "cat ~/"*".backup'"*) echo /opt/test ;;
    *) echo "unexpected remote command: $cmd" >&2; exit 90 ;;
esac
EOF
chmod +x remote bin/*
git init -q project
echo '<Project />' >project/demo.csproj
git -C project add .
git -C project -c user.name=test -c user.email=test@example.invalid commit -qm fixture
echo old >server/deploy/version

check_master() {
    [[ $(grep -c 'Accepted publickey' server.log) == "$1" ]]
    [[ -S "$box/agent" && ! -e $(dirname "$(tail -n1 sockets)") ]]
    [[ ! -e server/current && -z $(find server -maxdepth 1 -name 'dnd-deploy.*' -print -quit) ]]
    [[ -z $(find "$box" -type p -print -quit) ]]
    if grep -Eq '/tmp/(app|backup)\.tar\.gz' commands; then exit 1; fi
    if grep -Rq synthetic-sudo .dnd/logs/; then exit 1; fi
}

deploy=("$DND" deploy --net -U "$USER" -H demo --ssh-agent -D "$box/project" -d /opt/test -s test)

"${deploy[@]}" <<<synthetic-sudo >output 2>&1
[[ $(cat server/deploy/version) == new && $(cat server/service) == active ]]
[[ $(tar -xOzf server/backup.tar.gz ./version) == old ]]
check_master 1
echo 'OK deploy, IdentityAgent + alias + config port, stdin, gzip upload, backup, restart, one authentication, cleanup'

restore=("$DND" restore -U "$USER" -H demo --ssh-agent -s test --last)
sed -i '/IdentityAgent/d; s/Port 2222/Port 2121/' client.conf
export SSH_AUTH_SOCK="$box/agent"
"${restore[@]}" -p 2222 <<<synthetic-sudo >output 2>&1
[[ $(cat server/deploy/version) == old && $(cat server/service) == active ]]
check_master 2
echo 'OK restore via SSH_AUTH_SOCK, override port, one authentication, files restored'

sed -i 's/Port 2121/Port 2222/; /IdentityFile/d; /IdentitiesOnly/d' client.conf
isolated_run() {
    setsid bash -c 'echo $$ >dnd.pid; exec "$@"' -- "$@" <<<synthetic-sudo >output 2>&1
}

touch server/failed
echo TERM >server/interrupt-rollback
status=0
isolated_run "${deploy[@]}" || status=$?
[[ $status == 1 && ! -e server/interrupt-rollback ]]
grep -F "Откат выполнен" output > /dev/null
[[ $(cat server/deploy/version) == old && $(cat server/service) == active ]]
check_master 3
echo 'OK automatic rollback finishes after TERM, failure status, one authentication'
rm server/failed

cp host ".ssh/private key.pub"
cat host host.pub >.ssh/mixed.pub
ln -s "$box/host" .ssh/link.pub
(
    source "$(dirname "$DND")/lib/pipelines/net.sh"
    public_identity '~/.ssh/public key.pub'
    if public_identity '~/.ssh/link.pub'; then exit 28; fi
)

for command in deploy restore; do
    args=("$command")
    [[ $command == restore ]] || args+=(--net -d /opt/test)
    args+=(-U "$USER" -H demo -s test --ssh-agent)
    if "$DND" "${args[@]}" -i "$box/client.pub" </dev/null >output 2>&1; then exit 21; fi
    grep -F "нельзя объединить" output > /dev/null
    if "$DND" "${args[@]}" -p 2223 <<<synthetic-sudo >output 2>&1; then exit 22; fi
    grep -F 'не удалось открыть SSH' output > /dev/null
    if SSH_AUTH_SOCK="$box/absent" "$DND" "${args[@]}" <<<synthetic-sudo >output 2>&1; then exit 23; fi
    grep -F 'агент SSH недоступен' output > /dev/null
    for path in "$box/host" "$box/.ssh/private key.pub" "$box/.ssh/link.pub" "$box/.ssh/mixed.pub"; do
        printf '    IdentityFile "%s"\n' "$path" >>client.conf
        if "$DND" "${args[@]}" </dev/null >output 2>&1; then exit 24; fi
        grep -F 'IdentityFile' output >/dev/null
        sed -i '$d' client.conf
    done
    echo "OK $command rejects -i, unknown server, unavailable agent and private key config"
done
if "${restore[@]}" </dev/null >output 2>&1; then exit 25; fi
check_master 4
echo 'OK EOF on sudo prompt stops master, agent still running'

touch disconnect
if "${restore[@]}" <<<synthetic-sudo >output 2>&1; then exit 26; fi
grep -F 'Не удалось подключиться' output >/dev/null
check_master 5
echo 'OK disconnected master fails without reconnecting'

touch server/lose-connection
if "${deploy[@]}" <<<synthetic-sudo >output 2>&1; then exit 27; fi
grep -F 'Критическая ошибка при откате' output >/dev/null
grep -F 'Не удалось удалить временный каталог /tmp/dnd-deploy.' output >/dev/null
# Без связи каталог не удалить. Сохраняем его отдельно до завершения теста.
read -r orphan <server/current
[[ $orphan =~ ^dnd-deploy\.[a-zA-Z0-9]{10}$ && -s server/$orphan/app.tar.gz ]]
mv "server/$orphan" server/orphan
rm server/current
check_master 6
echo 'OK failed rollback reported on connection loss'

rm server/lose-connection
interrupt_stage() {
    local signal="$1" status=0
    shift
    echo "$signal" >server/interrupt
    isolated_run "$@" || status=$?
    [[ $status == 130 && ! -e server/interrupt ]]
    [[ ! -e .dnd/.env ]]
}

for signal in INT TERM HUP; do
    echo old >server/deploy/version
    echo "$signal" >server/interrupt-rollback
    interrupt_stage "$signal" "${deploy[@]}"
    [[ $(cat server/deploy/version) == old && $(cat server/service) == active ]]
    [[ ! -e server/interrupt-rollback && ! -e server/current ]]
    [[ -z $(find .dnd/worktrees -mindepth 1 -print -quit) ]]
    interrupt_stage "$signal" "${restore[@]}"
    grep -F 'Восстановление прервано' output >/dev/null
    [[ ! -e server/deploy/version && $(cat server/service) == inactive ]]
    echo "OK repeated $signal allows rollback, interrupted restore warns, exit 130"
done
check_master 12

echo old >server/deploy/version
touch server/corrupt
interrupt_stage TERM "${deploy[@]}"
grep -F 'архив недоступен или повреждён' output >/dev/null
[[ $(cat server/deploy/version) == partial && $(cat server/service) == inactive ]]
check_master 13
echo 'OK invalid archive prevents destructive rollback'

touch server/fail-upload
if "${deploy[@]}" --no-backup <<<synthetic-sudo >output 2>&1; then exit 29; fi
grep -F 'Не удалось загрузить архив' output >/dev/null
check_master 14
rm server/fail-upload
"${deploy[@]}" --no-backup <<<synthetic-sudo >output 2>&1
[[ $(cat server/deploy/version) == new && $(cat server/service) == active ]]
check_master 15
echo 'OK --no-backup cleans the temporary directory on upload failure and success'

touch server/interrupt-upload
status=0
isolated_run "${deploy[@]}" --no-backup || status=$?
[[ $status == 130 && ! -e server/interrupt-upload ]]
check_master 16
echo 'OK TERM during upload cleans the temporary directory and progress pipe'
