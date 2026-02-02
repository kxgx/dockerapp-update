#!/bin/bash

# ============================================
# Docker容器更新工具 - 修复版
# ============================================

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 日志函数
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ==================== 权限检查 ====================
check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "此脚本必须使用root用户运行！"
        echo "请使用: sudo $0"
        exit 1
    fi
    log_success "权限检查通过（root用户）"
}

# ==================== 主菜单 ====================
show_menu() {
    clear
    echo "========================================="
    echo "    Docker容器更新工具 - 修复版"
    echo "========================================="
    echo ""
    
    log_info "正在运行的Docker容器："
    echo ""
    
    if ! docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Status}}" 2>/dev/null; then
        log_error "无法获取Docker容器列表！"
        exit 1
    fi
    
    echo ""
    echo "========================================="
    echo ""
}

# ==================== 选择容器 ====================
select_container() {
    local containers=($(docker ps --format "{{.Names}}"))
    
    if [ ${#containers[@]} -eq 0 ]; then
        log_error "没有找到正在运行的容器！"
        exit 1
    fi
    
    echo "请选择要更新的容器："
    for i in "${!containers[@]}"; do
        echo "  $((i+1)). ${containers[$i]}"
    done
    echo "  0. 退出"
    echo ""
    
    while true; do
        read -p "请输入选择 [0-${#containers[@]}]: " choice
        
        if [[ $choice -eq 0 ]]; then
            log_info "退出脚本"
            exit 0
        fi
        
        if [[ $choice -ge 1 && $choice -le ${#containers[@]} ]]; then
            selected_container="${containers[$((choice-1))]}"
            log_info "已选择容器: $selected_container"
            break
        else
            log_error "无效选择，请重新输入"
        fi
    done
}

# ==================== 获取容器配置 ====================
get_container_config() {
    local container_name="$1"
    
    log_info "正在获取容器配置..."
    
    # 获取镜像名称
    image_name=$(docker inspect --format='{{.Config.Image}}' "$container_name" 2>/dev/null | cut -d: -f1)
    if [ -z "$image_name" ]; then
        log_error "无法获取容器镜像信息！"
        return 1
    fi
    
    # 获取重启策略
    restart_policy=$(docker inspect --format='{{.HostConfig.RestartPolicy.Name}}' "$container_name" 2>/dev/null || echo "no")
    
    # 获取网络模式
    network_mode=$(docker inspect --format='{{.HostConfig.NetworkMode}}' "$container_name" 2>/dev/null || echo "bridge")
    
    # 获取卷映射
    volumes=$(docker inspect --format='{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}}:{{.Destination}} {{end}}{{end}}' "$container_name" 2>/dev/null || echo "")
    
    # 获取环境变量
    env_vars=$(docker inspect --format='{{range .Config.Env}}{{.}} {{end}}' "$container_name" 2>/dev/null || echo "")
    
    # 显示配置信息
    echo ""
    log_info "容器配置信息："
    echo "  容器名称: $container_name"
    echo "  镜像名称: $image_name"
    echo "  网络模式: $network_mode"
    echo "  重启策略: $restart_policy"
    
    if [ -n "$volumes" ]; then
        echo "  卷映射:"
        for vol in $volumes; do
            if [ -n "$vol" ] && [ "$vol" != "" ]; then
                echo "    - $vol"
            fi
        done
    fi
    
    if [ -n "$env_vars" ]; then
        echo "  环境变量:"
        for env in $env_vars; do
            if [ -n "$env" ] && [ "$env" != "" ]; then
                echo "    - $env"
            fi
        done
    fi
    
    echo ""
    return 0
}

# ==================== 确认更新 ====================
confirm_update() {
    log_warning "警告：此操作将执行以下步骤："
    echo "  1. 拉取最新镜像: ${image_name}:latest"
    echo "  2. 停止容器: $selected_container"
    echo "  3. 删除旧容器"
    echo "  4. 使用相同配置创建新容器"
    echo ""
    log_warning "注意：此操作会删除旧容器，但不会删除映射到本地的数据。"
    echo ""
    
    while true; do
        read -p "是否继续？ [y/N]: " confirm
        case $confirm in
            [Yy]* )
                log_info "开始更新流程..."
                break
                ;;
            [Nn]* )
                log_info "用户取消更新"
                exit 0
                ;;
            * )
                echo "请输入 y 或 n"
                ;;
        esac
    done
}

# ==================== 执行更新 ====================
update_container() {
    local container_name="$1"
    local image_name="$2"
    
    log_info "正在更新容器: $container_name"
    
    # 步骤1: 拉取最新镜像
    log_info "步骤1: 拉取最新镜像..."
    if docker pull "${image_name}:latest" 2>/dev/null; then
        log_success "镜像拉取成功: ${image_name}:latest"
    else
        log_error "镜像拉取失败！"
        exit 1
    fi
    
    # 步骤2: 停止旧容器
    log_info "步骤2: 停止容器..."
    if docker stop "$container_name" 2>/dev/null; then
        log_success "容器已停止"
    else
        log_error "停止容器失败！"
        exit 1
    fi
    
    # 步骤3: 删除旧容器
    log_info "步骤3: 删除容器..."
    if docker rm "$container_name" 2>/dev/null; then
        log_success "容器已删除"
    else
        log_error "删除容器失败！"
        exit 1
    fi
    
    # 步骤4: 构建新容器命令
    log_info "步骤4: 构建新容器命令..."
    
    # 基础命令
    cmd="docker run -d --name $container_name"
    
    # 添加重启策略
    if [[ $restart_policy != "no" ]]; then
        cmd="$cmd --restart=$restart_policy"
    fi
    
    # 添加网络模式
    if [[ $network_mode != "default" ]] && [[ $network_mode != "bridge" ]]; then
        cmd="$cmd --net=$network_mode"
    fi
    
    # 添加卷映射
    if [ -n "$volumes" ]; then
        for vol in $volumes; do
            if [ -n "$vol" ] && [ "$vol" != "" ]; then
                cmd="$cmd -v $vol"
            fi
        done
    fi
    
    # 添加环境变量
    if [ -n "$env_vars" ]; then
        for env in $env_vars; do
            if [ -n "$env" ] && [ "$env" != "" ]; then
                cmd="$cmd -e \"$env\""
            fi
        done
    fi
    
    # 添加镜像
    cmd="$cmd ${image_name}:latest"
    
    echo ""
    log_info "新容器运行命令："
    echo ""
    echo "$cmd" | fold -w 80 -s | sed 's/^/  /'
    echo ""
    
    # 确认执行
    read -p "按回车键开始执行此命令，或按Ctrl+C取消..."
    
    # 步骤5: 运行新容器
    log_info "步骤5: 启动新容器..."
    
    if eval "$cmd" 2>/dev/null; then
        log_success "新容器启动成功！"
    else
        log_error "启动新容器失败！"
        echo ""
        echo "请尝试手动执行以下命令："
        echo "$cmd"
        exit 1
    fi
    
    # 步骤6: 验证更新
    log_info "步骤6: 验证更新..."
    sleep 2
    
    if docker ps | grep -q "$container_name" 2>/dev/null; then
        log_success "✅ 更新完成！"
        echo ""
        log_info "新容器状态："
        docker ps --filter "name=$container_name" --format "table {{.Names}}\t{{.Image}}\t{{.Status}}"
    else
        log_error "容器未正常运行"
        docker logs "$container_name" --tail 10 2>/dev/null || echo "无法获取日志"
    fi
}

# ==================== 主函数 ====================
main() {
    check_root
    show_menu
    select_container
    get_container_config "$selected_container"
    confirm_update
    update_container "$selected_container" "$image_name"
    log_success "脚本执行完毕！"
}

# ==================== 脚本入口 ====================
trap 'echo ""; log_info "更新被用户中断"; exit 1' INT
main "$@"