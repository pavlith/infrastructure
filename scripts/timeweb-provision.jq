def one:
  if length == 1 then .[0] else error("Ожидался один JSON-документ.") end;

def positive: type == "number" and . > 0 and . == floor and . <= 9007199254740991;
def integer:
  if type == "string" and test("^[1-9][0-9]*$") then tonumber else . end;
def require($ok; $message): if $ok then . else error($message) end;
def region_code: type == "string" and test("^[a-z][a-z0-9-]*-[0-9]+$");
def text_field: strings // null;
def number_field: numbers // null;
def bool_field: if type == "boolean" then . else null end;

def source:
  .server as $s |
  [$s.disks[] | select(.is_system == true)] as $disks |
  require(($disks|length) == 1 and ($disks[0].size|positive)
    and ($disks[0].type|type == "string")
    and ($s.id|positive) and ($s.cpu|positive) and ($s.ram|positive)
    and ($s.location|region_code); "Неполная конфигурация исходного VPS.") |
  {id:$s.id, name:($s.name|text_field), region:$s.location,
   availability_zone:($s.availability_zone|select(. == null or region_code)),
   os:($s.os|{name:(.name|text_field), version:(.version|text_field)}),
   configuration: {
     mode:(if $s.preset_id then "preset" elif $s.configurator_id then "configurator" else "unknown" end),
     preset_id:($s.preset_id|number_field), configurator_id:($s.configurator_id|number_field),
     cpu:$s.cpu, ram_mb:$s.ram, disk_mb:$disks[0].size, disk_type:$disks[0].type,
     cpu_frequency_ghz:($s.cpu_frequency|text_field), dedicated_cpu:($s.is_dedicated_cpu|bool_field),
     gpu:($s.gpu|number_field), bandwidth_mbps:($s.bandwidth|number_field)
   }};

def presets:
  .server_presets | arrays | map({
    id:(.id|number_field), region:(.location|text_field), cpu:(.cpu|number_field),
    ram_mb:(.ram|number_field), disk_mb:(.disk|number_field), disk_type:(.disk_type|text_field),
    bandwidth_mbps:(.bandwidth|number_field), cpu_frequency_ghz:(.cpu_frequency|text_field),
    dedicated_cpu:(.is_dedicated_cpu|bool_field), price:(.price|number_field),
    family:(.vds_node_configuration_name|text_field), tariff_type:(.preset_type|text_field),
    zone:(.availability_zone | if region_code then . else null end), tags:[.tags[]?|strings]
  });

def configurators:
  .server_configurators | arrays | map({
    id:(.id|number_field), region:(.location|text_field), disk_type:(.disk_type|text_field),
    cpu_frequency_ghz:(.cpu_frequency|text_field), tags:[.tags[]?|strings],
    zone:(.availability_zone | if region_code then . else null end),
    limits:(.requirements | {
      cpu:[(.cpu_min,.cpu_max,.cpu_step)|number_field],
      ram_mb:[(.ram_min,.ram_max,.ram_step)|number_field],
      disk_mb:[(.disk_min,.disk_max,.disk_step)|number_field],
      bandwidth_mbps:[(.network_bandwidth_min,.network_bandwidth_max,.network_bandwidth_step)|number_field]
    })
  });

def ubuntu:
  .servers_os | arrays | map(select(.name == "ubuntu" and .version == "26.04" and (.id|positive)) |
    {id,name,version,codename:(.version_codename|text_field),
     requirements:(.requirements | {cpu_min:(.cpu_min|number_field),ram_min_mb:(.ram_min|number_field),
       disk_min_mb:(.disk_min|number_field),bandwidth_min_mbps:(.bandwidth_min|number_field)}),
     regional_availability:"unconfirmed"});

def keys_catalog:
  .ssh_keys | arrays | map({id:(.id|number_field),name:(.name|text_field),is_default:(.is_default|bool_field)});

def projects:
  .projects | arrays | map(.id | select(positive));

def created:
  .server | select(.id|positive) |
  {id,name:(.name|text_field),region:(.location|text_field),status:(.status|text_field),
   public_ipv4:([.networks[]? | select(.type == "public") | .ips[]? |
     select(.type == "ipv4") | .ip | strings] | first // null)};

def request:
  ["SOURCE_ID","CPU","RAM","DISK","PRESET_ID","CONFIGURATOR_ID","SSH_KEY_ID","PROJECT_ID"] as $numbers |
  ($numbers + ["NAME","HOSTNAME","REGION","CLOUD_INIT"]) as $allowed |
  require(type == "object" and ((keys - $allowed)|length) == 0; "Неизвестное поле конфигурации.") |
  with_entries(if .key as $key | $numbers | index($key) then .value |= integer else . end) |
  if has("NAME") then . else .NAME = "new-vps" end |
  require(.SOURCE_ID|positive; "Укажите положительный числовой SOURCE_ID.") |
  require(all(to_entries[]; .key as $key | if ($numbers|index($key)) != null then (.value|positive) else true end);
    "ID, CPU, RAM и DISK должны быть положительными целыми числами.") |
  require(.NAME | type == "string" and length > 0 and length <= 100 and test("\\S") and (test("[[:cntrl:]]")|not);
    "NAME должен содержать от 1 до 100 символов.") |
  require((has("HOSTNAME")|not) or (.HOSTNAME | type == "string" and length <= 253 and
    test("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$"));
    "HOSTNAME должен быть допустимым DNS-именем.") |
  require((has("REGION")|not) or (.REGION|region_code); "Некорректный REGION.") |
  require((has("CLOUD_INIT")|not) or (.CLOUD_INIT | type == "string" and length > 0 and (test("[[:cntrl:]]")|not));
    "Укажите путь к CLOUD_INIT.") |
  require((has("PRESET_ID") and (has("CONFIGURATOR_ID") or has("CPU") or has("RAM") or has("DISK")))|not;
    "PRESET_ID несовместим с CONFIGURATOR_ID, CPU, RAM и DISK.");

def same_hardware($original):
  .cpu == $original.cpu and .ram_mb == $original.ram_mb and
  .disk_mb == $original.disk_mb and .disk_type == $original.disk_type and
  ($original.cpu_frequency_ghz == null or .cpu_frequency_ghz == $original.cpu_frequency_ghz) and
  ($original.dedicated_cpu == null or .dedicated_cpu == $original.dedicated_cpu) and
  ($original.bandwidth_mbps == null or .bandwidth_mbps == $original.bandwidth_mbps) and
  ($original.tariff_type == null or .tariff_type == $original.tariff_type);

def fits($n; $limit):
  ($limit | length == 3 and all(.[]; positive)) and
  $n >= $limit[0] and $n <= $limit[1] and ($n % $limit[2] == 0);

def bandwidth_usable($n; $limit):
  fits($n; $limit) and ($n == $limit[0] or ($n >= 100 and $n <= 1000 and $n % 100 == 0));

# Сопоставление класса CPU по общим тегам каталога, с проверкой частоты и типа диска.
def with_cpu_class($presets; $original):
  . as $c |
  [$presets[] | select(.region == $c.region and .disk_type == $c.disk_type and
    .cpu_frequency_ghz == $c.cpu_frequency_ghz and (.tags - $c.tags != .tags)) |
    .dedicated_cpu | booleans] | unique |
  {dedicated_cpu:(if $c.id == $original.configurator_id then $original.dedicated_cpu
    elif length == 1 then .[0] else null end)} + $c;

def for_preset:
  del(.id,.region,.zone,.price,.tags) + {mode:"preset",preset_id:.id,configurator_id:null,gpu:0};

def for_configurator($wanted; $original):
  .limits.bandwidth_mbps[0] as $minimum |
  (if $original.bandwidth_mbps and bandwidth_usable($original.bandwidth_mbps; .limits.bandwidth_mbps)
   then $original.bandwidth_mbps else $minimum end) as $bandwidth |
  {mode:"configurator",preset_id:null,configurator_id:.id,gpu:0, family:null,tariff_type:null,
   cpu:$wanted.cpu,ram_mb:$wanted.ram_mb,disk_mb:$wanted.disk_mb,
   disk_type,cpu_frequency_ghz,dedicated_cpu,
   bandwidth_mbps:$bandwidth, bandwidth_override_mbps:(if $bandwidth == $minimum then null else $bandwidth end)};

def source_offer($s; $catalog; $id):
  $catalog | map(select(.id == $id and .region == $s.region and (.id|positive))) | first;

def original_configuration($s; $preset; $config):
  $s.configuration + {family:$preset.family, tariff_type:$preset.tariff_type, bandwidth_mbps:(
    $s.configuration.bandwidth_mbps // $preset.bandwidth_mbps //
    (if $config.limits.bandwidth_mbps[0] == $config.limits.bandwidth_mbps[1]
      then $config.limits.bandwidth_mbps[0] else null end))};

def plan:
  . as [$r,$s,$presets,$configs,$images,$keys,$projects,$user_data] |
  require($s.id == $r.SOURCE_ID; "API вернул другой исходный VPS.") |
  require($s.configuration.gpu == null or $s.configuration.gpu == 0; "Планирование VPS с GPU не поддерживается.") |
  ($r.REGION // $s.region) as $region |
  (if $region == $s.region then $s.availability_zone else null end) as $inherited_zone |
  source_offer($s; $presets; $s.configuration.preset_id) as $origin_preset |
  source_offer($s; $configs; $s.configuration.configurator_id) as $origin_config |
  original_configuration($s; $origin_preset; $origin_config) as $original |
  ($presets | map(select(.region == $region and (.id|positive)))) as $regional_presets |
  ($configs | map(select(.region == $region and (.id|positive)) | with_cpu_class($presets; $original))) as $regional_configs |
  ($regional_presets | map(select(.zone == null or $inherited_zone == null or .zone == $inherited_zone))) as $usable_presets |
  ($regional_configs | map(select(.zone == null or $inherited_zone == null or .zone == $inherited_zone))) as $usable_configs |
  {cpu:($r.CPU // $original.cpu),ram_mb:($r.RAM // $original.ram_mb),disk_mb:($r.DISK // $original.disk_mb)} as $wanted |
  ($r | has("CPU") or has("RAM") or has("DISK") or has("CONFIGURATOR_ID") or
    ($original.mode == "configurator" and (has("PRESET_ID")|not))) as $individual |
  (if $r.PRESET_ID then $usable_presets | map(select(.id == $r.PRESET_ID)) | first
   elif $individual then null
   else
     $usable_presets | map(select(same_hardware($original))) |
     if any(.[]; .id == $original.preset_id) then map(select(.id == $original.preset_id)) | first
     else map(select($origin_preset.price == null or (.price != null and .price <= $origin_preset.price))) |
       if length == 1 then .[0]
       elif $origin_preset.price != null then sort_by(.price,.id) | first
       else null end
     end
   end) as $preset |
  (if $individual then
    $usable_configs | map(select(fits($wanted.cpu; .limits.cpu) and fits($wanted.ram_mb; .limits.ram_mb)
      and fits($wanted.disk_mb; .limits.disk_mb) and (.limits.bandwidth_mbps as $limit | fits($limit[0]; $limit)))) |
    if $r.CONFIGURATOR_ID then map(select(.id == $r.CONFIGURATOR_ID)) | first
    else map(select(.disk_type == $original.disk_type and
      ($original.cpu_frequency_ghz == null or .cpu_frequency_ghz == $original.cpu_frequency_ghz) and
      ($original.dedicated_cpu == null or .dedicated_cpu == $original.dedicated_cpu) and
      ($original.bandwidth_mbps == null or bandwidth_usable($original.bandwidth_mbps; .limits.bandwidth_mbps)))) |
      if any(.[]; .id == $original.configurator_id) then map(select(.id == $original.configurator_id)) | first
      elif length == 1 then .[0] else null end
    end
   else null end) as $config |
  if $preset == null and $config == null then
    {error:"Нет подходящей конфигурации. Проверьте варианты и явно укажите PRESET_ID или CONFIGURATOR_ID.",
     region:$region, presets:($regional_presets | map(del(.tags,.region))),
     configurators:($regional_configs | map(del(.tags,.region)))}
  else
    (if $preset then $preset|for_preset else $config|for_configurator($wanted; $original) end) as $chosen |
    require(($chosen.cpu|positive) and ($chosen.ram_mb|positive) and ($chosen.disk_mb|positive)
      and ($chosen.disk_type | type == "string"); "Каталог вернул неполную конфигурацию VPS.") |
    require(($images|length) == 1; "В каталоге нужен один однозначно определённый Ubuntu 26.04.") |
    $images[0] as $image |
    $image.requirements as $requirements |
    require($chosen.cpu >= ($requirements.cpu_min // 0) and
      $chosen.ram_mb >= ($requirements.ram_min_mb // 0) and
      $chosen.disk_mb >= ($requirements.disk_min_mb // 0) and
      ($chosen.bandwidth_mbps // 0) >= ($requirements.bandwidth_min_mbps // 0);
      "Конфигурация не удовлетворяет требованиям образа.") |
    ($preset.zone // $config.zone // $inherited_zone) as $zone |
    ($keys | map(select((.id|positive) and
      (if $r.SSH_KEY_ID then .id == $r.SSH_KEY_ID else .is_default == true end)))) as $selected_keys |
    require(($selected_keys|length) == 1; "Не найден однозначный SSH-ключ Timeweb. Укажите SSH_KEY_ID.") |
    require($r.PROJECT_ID == null or ($projects|index($r.PROJECT_ID)) != null; "PROJECT_ID отсутствует в аккаунте.") |
    {version:1, request:$r,
     source:($s + {configuration:$original}),
     target:{name:$r.NAME,hostname:$r.HOSTNAME,region:$region,
       availability_zone:$zone,
       configuration:$chosen, image:$image, ssh:($selected_keys[0] + {password_auth:false}),
       network:{public_ipv4:"new"}, project_id:$r.PROJECT_ID, cloud_init:$user_data},
     price:{preset_catalog:$preset.price, currency:(if $preset.price != null then "RUB" else null end), total_confirmed:false},
     notes:["Для нового VPS будет выделен отдельный публичный IPv4. Исходный VPS останется без изменений.",
       "Каталог образов CLI не подтверждает доступность Ubuntu 26.04 в выбранном регионе.",
       "Полная стоимость с IPv4 и условиями аккаунта требует проверки в Timeweb.",
       (if $zone == null then "Зону назначит Timeweb." else empty end)]} |
    .differences = (
      [{parameter:"region", source:.source.region, target:.target.region},
       {parameter:"availability_zone", source:.source.availability_zone, target:.target.availability_zone},
       {parameter:"image", source:.source.os, target:(.target.image|{name,version})}] +
      ([.source.configuration,.target.configuration] |
       .[0] as $before | .[1] as $after |
       [($before | keys[]) as $k | {parameter:$k,source:$before[$k],target:$after[$k]}]) |
      map(select(.source != .target)))
  end;
