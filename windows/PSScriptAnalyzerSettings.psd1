@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # These scripts talk to the person running them.
        'PSAvoidUsingWriteHost'
        # These helpers only read or add a rule; the caller decides what happens.
        'PSUseShouldProcessForStateChangingFunctions'
        'PSUseSingularNouns'
    )
}
