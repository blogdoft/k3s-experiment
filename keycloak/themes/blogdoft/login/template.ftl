<#-- Copia de keycloak.v2/login/template.ftl (26.7.x) com a classe glass-page no body; o visual vem do CSS. -->
<#import "field.ftl" as field>
<#import "footer.ftl" as loginFooter>
<#import "theme-resources.ftl" as themeResourceTags>
<#macro username>
  <#assign label>
    <#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if>
  </#assign>
  <@field.group name="username" label=label>
    <div class="${properties.kcInputGroup}">
      <div class="${properties.kcInputGroupItemClass} ${properties.kcFill}">
        <span class="${properties.kcInputClass} ${properties.kcFormReadOnlyClass}">
          <input id="kc-attempted-username" value="${auth.attemptedUsername}" readonly>
        </span>
      </div>
      <div class="${properties.kcInputGroupItemClass}">
        <button id="reset-login" class="${properties.kcFormPasswordVisibilityButtonClass} kc-login-tooltip" type="button" 
              aria-label="${msg('restartLoginTooltip')}" onclick="location.href='${url.loginRestartFlowUrl}'">
            <i class="fa-sync-alt fas" aria-hidden="true"></i>
            <span class="kc-tooltip-text">${msg("restartLoginTooltip")}</span>
        </button>
      </div>
    </div>
  </@field.group>
</#macro>

<#macro registrationLayout bodyClass="" displayInfo=false displayMessage=true displayRequiredFields=false>
<!DOCTYPE html>
<html class="${properties.kcHtmlClass!}" lang="${lang}"<#if realm.internationalizationEnabled> dir="${(locale.rtl)?then('rtl','ltr')}"</#if>>

<head>
    <meta charset="utf-8">
    <meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />
    <meta name="color-scheme" content="light${darkMode?then(' dark', '')}">
    <meta name="viewport" content="width=device-width, initial-scale=1">

    <#if properties.meta?has_content>
        <#list properties.meta?split(' ') as meta>
            <meta name="${meta?split('==')[0]}" content="${meta?split('==')[1]}"/>
        </#list>
    </#if>
    <title>${title!}</title>
    <#if themeResources?? && themeResources.favicons?has_content>
        <@themeResourceTags.renderFavicons themeResources.favicons url.resourcesPath />
    <#else>
        <link rel="icon" href="${url.resourcesPath}/img/favicon.ico" />
    </#if>
    <#if themeResources?? && themeResources.stylesCommon?has_content>
        <@themeResourceTags.renderStyles themeResources.stylesCommon url.resourcesCommonPath />
    <#elseif properties.stylesCommon?has_content>
        <#list properties.stylesCommon?split(' ') as style>
            <link href="${url.resourcesCommonPath}/${style}" rel="stylesheet" />
        </#list>
    </#if>
    <#if themeResources?? && themeResources.styles?has_content>
        <@themeResourceTags.renderStyles themeResources.styles url.resourcesPath />
    <#elseif properties.styles?has_content>
        <#list properties.styles?split(' ') as style>
            <link href="${url.resourcesPath}/${style}" rel="stylesheet" />
        </#list>
    </#if>
    <script type="importmap">
        {
            "imports": {
                "rfc4648": "${url.resourcesCommonPath}/vendor/rfc4648/rfc4648.js"
            }
        }
    </script>
    <#if darkMode>
      <script type="module" async blocking="render">
          <#outputformat "JavaScript">
          const DARK_MODE_CLASS = ${properties.kcDarkModeClass?c};
          const mediaQuery = window.matchMedia("(prefers-color-scheme: dark)");

          updateDarkMode(mediaQuery.matches);
          mediaQuery.addEventListener("change", (event) => updateDarkMode(event.matches));

          function updateDarkMode(isEnabled) {
            const { classList } = document.documentElement;

            if (isEnabled) {
              classList.add(DARK_MODE_CLASS);
            } else {
              classList.remove(DARK_MODE_CLASS);
            }
          }
          </#outputformat>
      </script>
    </#if>
    <#if themeResources?? && themeResources.scripts?has_content>
        <@themeResourceTags.renderScripts themeResources.scripts url.resourcesPath "text/javascript" />
    <#elseif properties.scripts?has_content>
        <#list properties.scripts?split(' ') as script>
            <script src="${url.resourcesPath}/${script}" type="text/javascript"></script>
        </#list>
    </#if>
    <#if scripts??>
        <#list scripts as script>
            <script src="${script}" type="text/javascript"></script>
        </#list>
    </#if>
    <script type="module" src="${url.resourcesPath}/js/passwordVisibility.js"></script>
    <script type="module">
        <#outputformat "JavaScript">
        import { startSessionPolling } from ${(url.resourcesPath + "/js/authChecker.js")?c};

        startSessionPolling(
            ${url.ssoLoginInOtherTabsUrl?c}
        );
        </#outputformat>
    </script>
    <script type="module">
        document.addEventListener("click", (event) => {
            const link = event.target.closest("a[data-once-link]");

            if (!link) {
                return;
            }

            if (link.getAttribute("aria-disabled") === "true") {
                event.preventDefault();
                return;
            }

            const { disabledClass } = link.dataset;

            if (disabledClass) {
                link.classList.add(...disabledClass.trim().split(/\s+/));
            }

            link.setAttribute("role", "link");
            link.setAttribute("aria-disabled", "true");
        });
    </script>
    <#if authenticationSession??>
        <script type="module">
             <#outputformat "JavaScript">
            import { checkAuthSession } from ${(url.resourcesPath + "/js/authChecker.js")?c};

            checkAuthSession(
                ${authenticationSession.authSessionIdHash?c}
            );
            </#outputformat>
        </script>
    </#if>
    <script>
      // Workaround for https://bugzilla.mozilla.org/show_bug.cgi?id=1404468
      const isFirefox = true;
    </script>
</head>

<body id="keycloak-bg" class="glass-page ${properties.kcBodyClass!}" data-page-id="login-${pageId}">
<div class="${properties.kcLogin!}">
  <div class="${properties.kcLoginContainer!}">
    <header id="kc-header" class="pf-v5-c-login__header">
      <div id="kc-header-wrapper" class="pf-v5-c-brand"><svg class="brand-logo" role="img" aria-label="Alcari" focusable="false" xmlns="http://www.w3.org/2000/svg" viewBox="24 30 460 138"><path fill="#9D93F3" fill-rule="evenodd" d="M 34,134 L 82,57 Q 90,44 104,44 Q 118,44 125,57 L 150,100 Q 155,114 142,114 L 125,114 Q 120,114 117,108 L 106,88 Q 104,84 102,88 L 65,145 Q 58,155 48,154 Q 31,154 34,134 Z"/><path fill="#C4B9FF" fill-rule="evenodd" d="M 103,126 H 150 Q 167,126 167,142 Q 167,158 150,158 H 103 Q 87,158 87,142 Q 87,126 103,126 Z"/><path fill="#FFFFFF" fill-rule="evenodd" transform="translate(0 17)" d="M450,65 L450,120 L466,120 L466,66 L465,65 Z M442,64 L433,64 L432,65 L430,65 L429,66 L428,66 L423,71 L422,70 L422,65 L407,65 L406,66 L406,120 L422,120 L422,90 L423,89 L423,87 L424,86 L424,85 L428,81 L429,81 L432,79 L442,79 L442,73 L443,72 L443,65 Z M344,71 L344,72 L340,76 L340,77 L338,80 L338,83 L337,84 L337,87 L336,88 L336,98 L337,99 L337,102 L338,103 L338,105 L339,106 L339,107 L340,108 L341,111 L346,116 L347,116 L349,118 L350,118 L353,120 L355,120 L356,121 L370,121 L371,120 L372,120 L373,119 L376,118 L378,116 L379,116 L380,117 L380,120 L396,120 L396,65 L381,65 L380,66 L380,68 L379,69 L378,69 L376,67 L375,67 L372,65 L370,65 L369,64 L357,64 L356,65 L354,65 L353,66 L352,66 L351,67 L348,68 L346,70 L345,70 Z M364,78 L368,78 L369,79 L371,79 L372,80 L373,80 L379,86 L379,88 L380,89 L380,97 L379,98 L378,101 L374,105 L373,105 L370,107 L363,107 L362,106 L360,106 L359,105 L358,105 L354,101 L354,100 L353,99 L353,96 L352,95 L352,90 L353,89 L353,87 L354,86 L354,85 L359,80 L360,80 L361,79 L363,79 Z M298,65 L295,67 L293,67 L292,68 L291,68 L283,76 L283,77 L281,79 L281,81 L280,82 L280,84 L279,85 L279,100 L280,101 L280,104 L281,105 L282,108 L285,111 L285,112 L292,118 L293,118 L296,120 L299,120 L300,121 L306,121 L307,122 L309,122 L310,121 L316,121 L317,120 L319,120 L320,119 L322,119 L324,117 L325,117 L332,110 L332,109 L330,107 L329,107 L327,105 L324,104 L322,102 L319,102 L316,105 L315,105 L312,107 L305,107 L304,106 L302,106 L297,102 L297,101 L295,98 L295,94 L294,93 L294,92 L295,91 L295,87 L296,86 L296,85 L300,81 L301,81 L304,79 L307,79 L308,78 L309,78 L310,79 L313,79 L314,80 L315,80 L317,82 L318,82 L320,84 L321,84 L323,82 L324,82 L325,81 L326,81 L328,79 L329,79 L332,76 L331,75 L331,74 L326,69 L325,69 L323,67 L321,67 L318,65 L315,65 L314,64 L302,64 L301,65 Z M190,76 L190,77 L188,80 L188,82 L187,83 L187,87 L186,88 L186,99 L187,100 L187,103 L189,106 L189,108 L191,110 L191,111 L197,117 L198,117 L200,119 L202,119 L203,120 L205,120 L206,121 L219,121 L220,120 L222,120 L223,119 L224,119 L226,117 L227,117 L228,116 L229,116 L230,117 L230,120 L245,120 L245,66 L244,65 L230,65 L230,68 L229,69 L228,69 L227,68 L226,68 L221,65 L219,65 L218,64 L208,64 L207,65 L204,65 L203,66 L202,66 L201,67 L198,68 Z M214,78 L217,78 L218,79 L220,79 L221,80 L224,81 L227,84 L227,85 L229,88 L229,97 L228,98 L227,101 L223,105 L222,105 L219,107 L212,107 L211,106 L208,105 L204,101 L204,100 L203,99 L203,97 L202,96 L202,89 L203,88 L203,86 L205,84 L205,83 L206,82 L207,82 L209,80 L210,80 L211,79 L213,79 Z M256,43 L255,44 L255,120 L261,120 L262,121 L263,120 L269,120 L270,121 L271,120 L271,44 L261,44 L260,43 L258,43 L257,44 Z M454,42 L450,46 L450,48 L449,49 L449,52 L450,53 L450,55 L452,57 L453,57 L456,59 L460,59 L461,58 L462,58 L465,55 L465,54 L466,53 L466,47 L465,46 L465,45 L462,42 Z"/></svg><span class="brand-name">${kcSanitize(msg("loginTitleHtml",(realm.displayNameHtml!'')))?no_esc}</span></div>
    </header>
    <main class="${properties.kcLoginMain!}">
      <div class="${properties.kcLoginMainHeader!}">
        <h1 class="${properties.kcLoginMainTitle!}" id="kc-page-title"><#nested "header"></h1>
        <#if realm.internationalizationEnabled  && locale.supported?size gt 1>
        <div class="${properties.kcLoginMainHeaderUtilities!}">
          <div class="${properties.kcInputClass!}">
            <select
              aria-label="${msg("languages")}"
              id="login-select-toggle"
              onchange="if (this.value) window.location.href=this.value"
            >
              <#list locale.supported?sort_by("label") as l>
                <option
                  value="${l.url}"
                  ${(l.languageTag == locale.currentLanguageTag)?then('selected','')}
                >
                  ${l.label}
                </option>
              </#list>
            </select>
            <span class="${properties.kcFormControlUtilClass}">
              <span class="${properties.kcFormControlToggleIcon!}">
                <svg
                  class="pf-v5-svg"
                  viewBox="0 0 320 512"
                  fill="currentColor"
                  aria-hidden="true"
                  role="img"
                  width="1em"
                  height="1em"
                >
                  <path
                    d="M31.3 192h257.3c17.8 0 26.7 21.5 14.1 34.1L174.1 354.8c-7.8 7.8-20.5 7.8-28.3 0L17.2 226.1C4.6 213.5 13.5 192 31.3 192z"
                  >
                  </path>
                </svg>
              </span>
            </span>
          </div>
        </div>
        </#if>
      </div>
      <div class="${properties.kcLoginMainBody!}">
        <#if !(auth?has_content && auth.showUsername() && !auth.showResetCredentials())>
            <#if displayRequiredFields>
                <div class="${properties.kcContentWrapperClass!}">
                    <div class="${properties.kcLabelWrapperClass!} subtitle">
                        <span class="${properties.kcInputHelperTextItemTextClass!}">
                          <span class="${properties.kcInputRequiredClass!}">*</span> ${msg("requiredFields")}
                        </span>
                    </div>
                </div>
            </#if>
        <#else>
            <#if displayRequiredFields>
                <div class="${properties.kcContentWrapperClass!}">
                    <div class="${properties.kcLabelWrapperClass!} subtitle">
                        <span class="${properties.kcInputHelperTextItemTextClass!}">
                          <span class="${properties.kcInputRequiredClass!}">*</span> ${msg("requiredFields")}
                        </span>
                    </div>
                    <div class="${properties.kcFormClass} ${properties.kcContentWrapperClass}">
                        <#nested "show-username">
                        <@username />
                    </div>
                </div>
            <#else>
                <div class="${properties.kcFormClass} ${properties.kcContentWrapperClass}">
                  <#nested "show-username">
                  <@username />
                </div>
            </#if>
        </#if>

        <#-- App-initiated actions should not see warning messages about the need to complete the action -->
        <#-- during login.                                                                               -->
        <#if displayMessage && message?has_content && (message.type != 'warning' || !isAppInitiatedAction??)>
            <div class="${properties.kcAlertClass!} pf-m-${(message.type = 'error')?then('danger', message.type)}">
                <div class="${properties.kcAlertIconClass!}">
                    <#if message.type = 'success'><span class="${properties.kcFeedbackSuccessIcon!}"></span></#if>
                    <#if message.type = 'warning'><span class="${properties.kcFeedbackWarningIcon!}"></span></#if>
                    <#if message.type = 'error'><span class="${properties.kcFeedbackErrorIcon!}"></span></#if>
                    <#if message.type = 'info'><span class="${properties.kcFeedbackInfoIcon!}"></span></#if>
                </div>
                <span class="${properties.kcAlertTitleClass!} kc-feedback-text">${message.summary}</span>
            </div>
        </#if>

        <#nested "form">

        <#if auth?has_content && auth.showTryAnotherWayLink()>
          <form id="kc-select-try-another-way-form" action="${url.loginAction}" method="post" novalidate="novalidate">
              <input type="hidden" name="tryAnotherWay" value="on"/>
              <a id="try-another-way" href="javascript:document.forms['kc-select-try-another-way-form'].requestSubmit()"
                  class="${properties.kcButtonSecondaryClass} ${properties.kcButtonBlockClass} ${properties.kcMarginTopClass}">
                    ${msg("doTryAnotherWay")}
              </a>
          </form>
        </#if>

        <#if switchOrganizationEnabled?? && switchOrganizationEnabled>
          <form id="kc-switch-organization-form" action="${url.loginAction}" method="post" novalidate="novalidate">
              <input type="hidden" name="switchOrganization" value="true"/>
              <a id="switch-organization" href="javascript:document.forms['kc-switch-organization-form'].requestSubmit()"
                  class="${properties.kcButtonSecondaryClass} ${properties.kcButtonBlockClass} ${properties.kcMarginTopClass}">
                    ${msg("doSwitchOrganization")}
              </a>
          </form>
        </#if>

          <div class="${properties.kcLoginMainFooter!}">
              <#nested "socialProviders">

              <#if displayInfo>
                  <div id="kc-info" class="${properties.kcLoginMainFooterBand!} ${properties.kcFormClass}">
                      <div id="kc-info-wrapper" class="${properties.kcLoginMainFooterBandItem!}">
                          <#nested "info">
                      </div>
                  </div>
              </#if>
          </div>
      </div>

        <div class="${properties.kcLoginMainFooter!}">
            <@loginFooter.content/>
        </div>
    </main>
  </div>
</div>
</body>
</html>
</#macro>
