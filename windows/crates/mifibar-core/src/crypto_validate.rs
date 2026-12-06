use crate::models::{SmsCounterInfo, SmsTag};
use chrono::{Datelike, Duration, FixedOffset, Local, NaiveDate, TimeZone, Timelike};
use regex::Regex;
use sha2::{Digest, Sha256};
use std::borrow::Cow;
use std::fmt;
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};

// MARK: - Device Name Validator

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DeviceNameValidationError {
    Empty,
    TooLong { max: usize },
    ForbiddenCharacters,
    ControlCharacters,
}

impl fmt::Display for DeviceNameValidationError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Empty => write!(f, "设备名称不能为空"),
            Self::TooLong { max } => write!(f, "设备名称不能超过 {max} 个字符"),
            Self::ForbiddenCharacters => write!(f, "设备名称不能包含 + ; \" \\ 字符"),
            Self::ControlCharacters => write!(f, "设备名称不能包含控制字符或换行"),
        }
    }
}

impl std::error::Error for DeviceNameValidationError {}

pub struct DeviceNameValidator;

impl DeviceNameValidator {
    fn is_control_scalar(c: char) -> bool {
        let v = c as u32;
        v < 0x20 || v == 0x7F || c.is_control()
    }

    /// Matches native F50 Pro `station_info.html` (`maxlength="32"`) + `device_name_check` (`/[\+;"\\]/`, trimmed).
    pub fn validate(raw: &str) -> Result<String, DeviceNameValidationError> {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err(DeviceNameValidationError::Empty);
        }
        if trimmed.chars().count() > 32 {
            return Err(DeviceNameValidationError::TooLong { max: 32 });
        }
        if trimmed.chars().any(Self::is_control_scalar) {
            return Err(DeviceNameValidationError::ControlCharacters);
        }
        if trimmed.chars().any(|c| matches!(c, '+' | ';' | '"' | '\\')) {
            return Err(DeviceNameValidationError::ForbiddenCharacters);
        }
        Ok(trimmed.to_string())
    }

    /// Sanitizes an existing hostname before inserting into `;`-delimited `BlackNameList`.
    pub fn sanitize_for_blacklist(raw: &str) -> String {
        let cleaned: String = raw
            .chars()
            .filter(|&c| !Self::is_control_scalar(c))
            .map(|c| if c == ';' { '_' } else { c })
            .collect();
        let trimmed = cleaned.trim();
        if trimmed.is_empty() {
            return "Unknown".to_string();
        }
        trimmed.chars().take(32).collect()
    }
}

// MARK: - Gateway IP Validator

pub struct GatewayIPValidator;

impl GatewayIPValidator {
    /// Strict 4 dotted-decimal octets, no leading zeros (prevents octal ambiguity), no port/scheme, RFC1918 only.
    pub fn is_valid_rfc1918(raw: &str) -> bool {
        if raw.is_empty() {
            return false;
        }
        let mut octets = [0u8; 4];
        let mut count = 0usize;
        for part in raw.split('.') {
            if count >= 4 {
                return false;
            }
            if !(1..=3).contains(&part.len()) {
                return false;
            }
            if !part.bytes().all(|b| b.is_ascii_digit()) {
                return false;
            }
            if part.len() > 1 && part.as_bytes()[0] == b'0' {
                return false;
            }
            let Ok(val) = part.parse::<u16>() else {
                return false;
            };
            if val > 255 {
                return false;
            }
            octets[count] = val as u8;
            count += 1;
        }
        if count != 4 {
            return false;
        }

        let o0 = octets[0];
        let o1 = octets[1];
        o0 == 10 || (o0 == 172 && (16..=31).contains(&o1)) || (o0 == 192 && o1 == 168)
    }
}

// MARK: - SMS Composer Helper (UTF-16 Code Units)

pub struct SmsComposerHelper;

impl SmsComposerHelper {
    pub const SINGLE_PART_LIMIT: usize = 70;
    pub const CONCAT_PART_SIZE: usize = 67;
    pub const MAX_PARTS: usize = 5;
    pub const MAX_CODE_UNITS: usize = 335; // 5 * 67

    fn normalize_newlines_cow(text: &str) -> Cow<'_, str> {
        if !text.contains('\r') {
            return Cow::Borrowed(text);
        }
        Cow::Owned(text.replace("\r\n", "\n").replace('\r', "\n"))
    }

    pub fn normalize_newlines(text: &str) -> String {
        Self::normalize_newlines_cow(text).into_owned()
    }

    pub fn counter_info(text: &str) -> SmsCounterInfo {
        let normalized = Self::normalize_newlines_cow(text);
        let units = normalized.encode_utf16().count();
        if units <= Self::SINGLE_PART_LIMIT {
            return SmsCounterInfo {
                code_units: units,
                current_cap: Self::SINGLE_PART_LIMIT,
                parts: 1,
                max_parts: Self::MAX_PARTS,
                is_over_limit: false,
            };
        }
        let parts = units.div_ceil(Self::CONCAT_PART_SIZE);
        let over = units > Self::MAX_CODE_UNITS;
        let cap = if over {
            Self::MAX_CODE_UNITS
        } else {
            parts * Self::CONCAT_PART_SIZE
        };
        SmsCounterInfo {
            code_units: units,
            current_cap: cap,
            parts,
            max_parts: Self::MAX_PARTS,
            is_over_limit: over,
        }
    }

    pub fn is_valid_recipient(raw: &str) -> bool {
        let trimmed = raw.trim();
        let char_count = trimmed.chars().count();
        if !(1..=20).contains(&char_count) {
            return false;
        }
        let has_digit = trimmed.bytes().any(|b| b.is_ascii_digit());
        let all_allowed = trimmed
            .chars()
            .all(|c| c.is_ascii_digit() || matches!(c, '+' | '*' | '#'));
        has_digit && all_allowed
    }

    /// Encodes SMS body from UTF-16 code units (after `\r\n` -> `\n` normalization) into 4-digit uppercase hex.
    pub fn encode_unicode_hex(text: &str) -> String {
        let normalized = Self::normalize_newlines_cow(text);
        let mut out = String::with_capacity(normalized.len() * 4);
        for unit in normalized.encode_utf16() {
            use std::fmt::Write;
            let _ = write!(&mut out, "{unit:04X}");
        }
        out
    }
}

// MARK: - OTP Extractor (UTF-16 Offset Exact Parity with NSString)

pub struct OtpExtractor;

impl OtpExtractor {
    const EXCLUDED_HOTLINES: [&'static str; 16] = [
        "10000", "10001", "10010", "10086", "10099", "12306", "12345", "95588", "95533", "95599",
        "95566", "95555", "95559", "95568", "95577", "95508",
    ];

    fn keyword_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)(?:验证码|校验码|动态码|动态密码|确认码|安全码|取件码|提货码|激活码|登录码|随机码|verification\s*code|security\s*code|auth(?:entication)?\s*code|passcode|\botp\b)").unwrap()
        })
    }

    fn g_code_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| Regex::new(r"(?i)\bG-(\d{6})\b").unwrap())
    }

    fn trailing_unit_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)^\s*(?:年|月|日|号|时|分|秒|分钟|小时|天|元|块|角|GB|MB|KB|TB|M|G|%|折)").unwrap()
        })
    }

    fn leading_noise_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)(?:尾号|末四位|后四位|卡号|订单|单号|编号|客服|致电|拨打|热线|电话|¥|￥|\$)\s*[:：为是]?\s*$").unwrap()
        })
    }

    pub fn extract_code(body: &str, tag: SmsTag) -> Option<String> {
        if tag != SmsTag::Read && tag != SmsTag::Unread {
            return None;
        }

        if let Some(caps) = Self::g_code_regex().captures(body) {
            if let Some(m) = caps.get(1) {
                return Some(m.as_str().to_string());
            }
        }

        // Short-circuit before building UTF-16 offset tables when no keyword or digit run exists.
        let kw_byte_ranges: Vec<(usize, usize)> = Self::keyword_regex()
            .find_iter(body)
            .map(|m| (m.start(), m.end()))
            .collect();
        if kw_byte_ranges.is_empty() {
            return None;
        }

        // Scan 4..=8 digit runs bounded by non-ASCII-alphanumeric characters (`(?<![0-9A-Za-z])\d{4,8}(?![0-9A-Za-z])`).
        let bytes = body.as_bytes();
        let mut digit_runs: Vec<(usize, usize)> = Vec::new();
        let mut i = 0usize;
        while i < bytes.len() {
            if bytes[i].is_ascii_digit() {
                let start = i;
                while i < bytes.len() && bytes[i].is_ascii_digit() {
                    i += 1;
                }
                let end = i;
                let len = end - start;
                let prev_alnum = start > 0 && bytes[start - 1].is_ascii_alphanumeric();
                let next_alnum = end < bytes.len() && bytes[end].is_ascii_alphanumeric();
                if (4..=8).contains(&len) && !prev_alnum && !next_alnum {
                    digit_runs.push((start, end));
                }
            } else {
                i += 1;
            }
        }
        if digit_runs.is_empty() {
            return None;
        }

        // Build UTF-8 byte index -> UTF-16 code unit offset table for exact NSString distance parity.
        let mut byte_to_u16 = vec![0usize; body.len() + 1];
        let mut u16_pos = 0usize;
        for (byte_idx, ch) in body.char_indices() {
            byte_to_u16[byte_idx] = u16_pos;
            u16_pos += ch.len_utf16();
        }
        byte_to_u16[body.len()] = u16_pos;
        let units: Vec<u16> = body.encode_utf16().collect();

        let kw_ranges_u16: Vec<(usize, usize)> = kw_byte_ranges
            .into_iter()
            .map(|(s, e)| (byte_to_u16[s], byte_to_u16[e]))
            .collect();

        struct Candidate {
            code: String,
            distance: usize,
            preferred_len_score: u8,
        }

        let mut candidates: Vec<Candidate> = Vec::new();
        for (b_start, b_end) in digit_runs {
            let token = &body[b_start..b_end];
            if Self::EXCLUDED_HOTLINES.contains(&token) {
                continue;
            }
            let r_loc = byte_to_u16[b_start];
            let r_end = byte_to_u16[b_end];

            if token.len() == 4 {
                if let Ok(yr) = token.parse::<i32>() {
                    if (2020..=2035).contains(&yr) {
                        let after_end = (r_end + 6).min(units.len());
                        if after_end > r_end {
                            let after_str = String::from_utf16_lossy(&units[r_end..after_end]);
                            if after_str.starts_with('-')
                                || after_str.starts_with('/')
                                || after_str.starts_with('.')
                            {
                                continue;
                            }
                        }
                    }
                }
            }

            // Check trailing units (up to 8 UTF-16 code units after token)
            let after_end = (r_end + 8).min(units.len());
            if after_end > r_end {
                let after_slice = String::from_utf16_lossy(&units[r_end..after_end]);
                if Self::trailing_unit_regex().is_match(&after_slice) {
                    continue;
                }
            }

            // Check leading noise (up to 10 UTF-16 code units before token)
            let before_start = r_loc.saturating_sub(10);
            if r_loc > before_start {
                let before_slice = String::from_utf16_lossy(&units[before_start..r_loc]);
                if Self::leading_noise_regex().is_match(&before_slice) {
                    continue;
                }
            }

            let min_dist = kw_ranges_u16
                .iter()
                .map(|&(k_start, k_end)| {
                    if r_loc >= k_end {
                        r_loc - k_end
                    } else {
                        k_start.saturating_sub(r_end)
                    }
                })
                .min()
                .unwrap_or(usize::MAX);

            let len_score = match token.len() {
                6 => 0,
                4 => 1,
                _ => 2,
            };
            candidates.push(Candidate {
                code: token.to_string(),
                distance: min_dist,
                preferred_len_score: len_score,
            });
        }

        candidates.sort_by(|a, b| {
            a.distance
                .cmp(&b.distance)
                .then_with(|| a.preferred_len_score.cmp(&b.preferred_len_score))
        });
        candidates.into_iter().next().map(|c| c.code)
    }
}

// MARK: - ZTE Crypto Helpers

pub struct ZteCrypto;

impl ZteCrypto {
    pub fn sha256_upper_hex(input: &str) -> String {
        let mut hasher = Sha256::new();
        hasher.update(input.as_bytes());
        let digest = hasher.finalize();
        let mut out = String::with_capacity(64);
        for b in digest {
            use std::fmt::Write;
            let _ = write!(&mut out, "{b:02X}");
        }
        out
    }

    pub fn sha256_lower_hex_bytes(data: &[u8]) -> String {
        let mut hasher = Sha256::new();
        hasher.update(data);
        let digest = hasher.finalize();
        let mut out = String::with_capacity(64);
        for b in digest {
            use std::fmt::Write;
            let _ = write!(&mut out, "{b:02x}");
        }
        out
    }

    pub fn login_password_digest(password: &str, ld: &str) -> String {
        let inner = Self::sha256_upper_hex(password);
        Self::sha256_upper_hex(&format!("{inner}{ld}"))
    }

    pub fn write_ad_signature(wa_inner_version: &str, cr_version: &str, rd: &str) -> String {
        let inner = Self::sha256_upper_hex(&format!("{wa_inner_version}{cr_version}"));
        Self::sha256_upper_hex(&format!("{inner}{rd}"))
    }

    pub fn short_card_hash(iccid: &str) -> String {
        let full = Self::sha256_lower_hex_bytes(iccid.as_bytes());
        full[..16].to_string()
    }
}

// MARK: - Civil TimeZone & ZTE Date Formatter

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CivilTimeZone {
    offset_seconds: i32,
}

impl CivilTimeZone {
    pub fn from_offset_seconds(offset_seconds: i32) -> Self {
        let clamped = offset_seconds.clamp(-14 * 3600, 14 * 3600);
        Self {
            offset_seconds: clamped,
        }
    }

    pub fn utc_plus_hours(hours: i32) -> Self {
        Self::from_offset_seconds(hours * 3600)
    }

    pub fn current() -> Self {
        let sec = Local::now().offset().local_minus_utc();
        Self::from_offset_seconds(sec)
    }

    pub fn offset_seconds(self) -> i32 {
        self.offset_seconds
    }

    pub fn fixed_offset(self) -> FixedOffset {
        FixedOffset::east_opt(self.offset_seconds)
            .unwrap_or_else(|| FixedOffset::east_opt(0).unwrap())
    }

    pub fn to_datetime(self, time: SystemTime) -> chrono::DateTime<FixedOffset> {
        let dur = time
            .duration_since(UNIX_EPOCH)
            .unwrap_or_else(|_| std::time::Duration::from_secs(0));
        let secs = dur.as_secs() as i64;
        let nsecs = dur.subsec_nanos();
        self.fixed_offset()
            .timestamp_opt(secs, nsecs)
            .single()
            .unwrap_or_else(|| self.fixed_offset().timestamp_opt(0, 0).unwrap())
    }

    pub fn make_time(
        self,
        year: i32,
        month: u32,
        day: u32,
        hour: u32,
        min: u32,
        sec: u32,
    ) -> Option<SystemTime> {
        let date = NaiveDate::from_ymd_opt(year, month, day)?;
        let naive = date.and_hms_opt(hour, min, sec)?;
        let dt = self.fixed_offset().from_local_datetime(&naive).single()?;
        let ts = dt.timestamp();
        let nsecs = dt.timestamp_subsec_nanos();
        if ts >= 0 {
            Some(UNIX_EPOCH + std::time::Duration::new(ts as u64, nsecs))
        } else {
            UNIX_EPOCH.checked_sub(std::time::Duration::new((-ts) as u64, 0))
        }
    }
}

impl Default for CivilTimeZone {
    fn default() -> Self {
        Self::current()
    }
}

pub struct ZteDateFormatter;

impl ZteDateFormatter {
    fn parse_timezone_offset_seconds(raw: &str) -> Option<i32> {
        if raw.is_empty() {
            return None;
        }
        let (sign, digits) = if let Some(rest) = raw.strip_prefix('+') {
            (1, rest)
        } else if let Some(rest) = raw.strip_prefix('-') {
            (-1, rest)
        } else {
            (1, raw)
        };
        if digits.is_empty() {
            return None;
        }
        if digits.len() >= 3 {
            if let Ok(val) = digits.parse::<i32>() {
                let hh = val / 100;
                let mm = val % 100;
                if (0..=14).contains(&hh) && (0..60).contains(&mm) {
                    return Some(sign * (hh * 3600 + mm * 60));
                }
            }
        }
        if let Ok(hours) = digits.parse::<i32>() {
            if hours.abs() <= 14 {
                return Some(sign * hours * 3600);
            }
        }
        None
    }

    /// Parses `"26,11,27,23,15,57,+0800"` or `"26;11;27;23;15;57;+8"` into `SystemTime`.
    pub fn parse_sms_date(raw: &str) -> Option<SystemTime> {
        Self::parse_sms_date_in_tz(raw, CivilTimeZone::current())
    }

    pub fn parse_sms_date_in_tz(raw: &str, default_tz: CivilTimeZone) -> Option<SystemTime> {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return None;
        }
        let sep = if trimmed.contains(';') { ';' } else { ',' };
        let parts: Vec<&str> = trimmed.split(sep).collect();
        if parts.len() < 6 {
            return None;
        }

        let mut year = parts[0].trim().parse::<i32>().ok()?;
        let month = parts[1].trim().parse::<u32>().ok()?;
        let day = parts[2].trim().parse::<u32>().ok()?;
        let hour = parts[3].trim().parse::<u32>().ok()?;
        let minute = parts[4].trim().parse::<u32>().ok()?;
        let second = parts[5].trim().parse::<u32>().ok()?;

        if (0..100).contains(&year) {
            year += 2000;
        }

        let mut tz = default_tz;
        if parts.len() >= 7 {
            let tz_raw = parts[6].trim();
            if let Some(parsed_sec) = Self::parse_timezone_offset_seconds(tz_raw) {
                tz = CivilTimeZone::from_offset_seconds(parsed_sec);
            }
        }

        tz.make_time(year, month, day, hour, minute, second)
    }

    pub fn format_display_time(raw: &str, now: SystemTime, tz: CivilTimeZone) -> String {
        let Some(date) = Self::parse_sms_date_in_tz(raw, tz) else {
            return raw.to_string();
        };
        let dt_date = tz.to_datetime(date);
        let dt_now = tz.to_datetime(now);

        let hm = format!("{:02}:{:02}", dt_date.hour(), dt_date.minute());
        if dt_date.date_naive() == dt_now.date_naive() {
            return hm;
        }
        if let Some(yesterday) = dt_now.date_naive().checked_sub_signed(Duration::days(1)) {
            if dt_date.date_naive() == yesterday {
                return format!("昨天 {hm}");
            }
        }
        if dt_date.year() == dt_now.year() {
            format!(
                "{:02}/{:02} {}",
                dt_date.month(),
                dt_date.day(),
                hm
            )
        } else {
            let yy = dt_date.year().rem_euclid(100);
            format!("{yy:02}/{:02}/{:02} {hm}", dt_date.month(), dt_date.day())
        }
    }

    /// Formats local time as `"YY;MM;DD;HH;mm;ss;+8"` matching ZTE `getCurrentTimeString()`.
    pub fn make_send_sms_time_string(date: SystemTime, tz: CivilTimeZone) -> String {
        let dt = tz.to_datetime(date);
        let yy = dt.year().rem_euclid(100);
        let mm = dt.month();
        let dd = dt.day();
        let hh = dt.hour();
        let mi = dt.minute();
        let ss = dt.second();
        let offset_hours = tz.offset_seconds() / 3600;
        let tz_part = if offset_hours >= 0 {
            format!("+{offset_hours}")
        } else {
            format!("{offset_hours}")
        };
        format!("{yy:02};{mm:02};{dd:02};{hh:02};{mi:02};{ss:02};{tz_part}")
    }
}
