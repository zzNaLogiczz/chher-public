package com.chhreader.chh_app;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Conservative subset of header_parser.dart for background checks. Unknown markup is ignored. */
public final class MessageHeader {
    private static final Pattern MEMBER = pattern("<(div|header|nav|section|aside|ul|li|span|p)\\b[^>]*?\\s"
        + "id\\s*=\\s*(?:['\"]um['\"]|um(?=[\\s>]))[^>]*>");
    private static final Pattern USER_LINK = pattern("<a\\b[^>]*?\\shref\\s*=\\s*(['\"])(.*?)\\1[^>]*>(.*?)</a\\s*>");
    private static final Pattern UID = pattern("(?:space-uid-|[?&]uid=)([1-9][0-9]*)(?:[.&]|$)");
    private static final Pattern USER_NAME = pattern("<(?:strong|span|div)\\b[^>]*?\\sclass\\s*=\\s*"
        + "(['\"])([^'\"]*)\\1[^>]*>\\s*(?=<a\\b)");
    private static final Pattern STRONG_NAME = pattern("<strong\\b[^>]*>\\s*(?=<a\\b)");
    private static final Pattern TAGS = pattern("<[^>]*>");
    public final String uid;
    public final int notices;
    public final int messages;

    private MessageHeader(String uid, int notices, int messages) {
        this.uid = uid;
        this.notices = notices;
        this.messages = messages;
    }

    private static Pattern pattern(String regex) {
        return Pattern.compile(regex, Pattern.CASE_INSENSITIVE | Pattern.DOTALL);
    }

    public static MessageHeader parse(String html) {
        return parse(html, 0);
    }

    static MessageHeader parse(String html, int memberOffset) {
        Matcher start = MEMBER.matcher(html);
        if (!start.find(memberOffset)) return null;
        Matcher tags = pattern("</?" + start.group(1) + "\\b[^>]*>").matcher(html);
        tags.region(start.end(), html.length());
        int depth = 1;
        int end = -1;
        while (tags.find()) {
            depth += tags.group().startsWith("</") ? -1 : 1;
            if (depth == 0) { end = tags.start(); break; }
        }
        if (end < 0) return null;
        String uid = userUid(html.substring(start.end(), end));
        if (uid == null) return null;
        // Discuz can place either badge outside the signed-in header.
        Integer notices = count(html, "myprompt");
        Integer messages = count(html, "pm_ntc");
        if (notices == null || messages == null) return null;
        return new MessageHeader(uid, notices, messages);
    }

    private static String userUid(String header) {
        Matcher names = USER_NAME.matcher(header);
        while (names.find()) {
            for (String name : names.group(2).split("\\s+")) {
                if (name.equals("vwmy")) {
                    String uid = userAt(header, names.end());
                    if (uid != null) return uid;
                }
            }
        }
        Matcher strong = STRONG_NAME.matcher(header);
        while (strong.find()) {
            String uid = userAt(header, strong.end());
            if (uid != null) return uid;
        }
        Matcher links = USER_LINK.matcher(header);
        while (links.find()) {
            String uid = linkUid(links);
            if (uid != null) return uid;
        }
        return null;
    }

    private static String userAt(String header, int offset) {
        Matcher link = USER_LINK.matcher(header).region(offset, header.length());
        return link.lookingAt() ? linkUid(link) : null;
    }

    private static String linkUid(Matcher link) {
        Matcher uid = UID.matcher(link.group(2).replace("&amp;", "&"));
        return uid.find() && !TAGS.matcher(link.group(3)).replaceAll("").trim().isEmpty() ? uid.group(1) : null;
    }

    private static Integer count(String header, String id) {
        Matcher link = pattern("<([a-z][a-z0-9-]*)\\b[^>]*?\\sid\\s*=\\s*(?:['\"]" + id
            + "['\"]|" + id + "(?=[\\s>]))[^>]*>(.*?)</\\1\\s*>").matcher(header);
        if (!link.find()) return 0;
        String body = link.group(2);
        if (id.equals("pm_ntc")) {
            Matcher classes = pattern("<[^>]*?\\sclass\\s*=\\s*(['\"])(.*?)\\1[^>]*>").matcher(body);
            String digits = null;
            while (classes.find()) {
                for (String name : classes.group(2).split("\\s+")) {
                    if (name.equals("prompt_news")) return 1;
                    if (digits == null && name.matches("prompt_news_[0-9]+")) {
                        digits = name.substring("prompt_news_".length());
                    }
                }
            }
            if (digits != null) return number(digits);
        } else {
            Matcher count = pattern("\\bclass\\s*=\\s*['\"][^'\"]*\\bprompt_news_([0-9]+)\\b").matcher(body);
            if (count.find()) return number(count.group(1));
        }
        Matcher count = pattern("([0-9]+)").matcher(body.replaceAll("<[^>]*>", ""));
        if (count.find()) return number(count.group(1));
        return 0;
    }

    private static Integer number(String value) {
        try { return Integer.valueOf(value); }
        catch (NumberFormatException ignored) { return null; }
    }
}
